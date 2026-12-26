import '../../core/formatting/payee_key.dart';
import '../../core/formatting/quoted_message.dart';
import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../home/reading_line.dart';
import '../../core/layout/mobile/seen_gate.dart';
import '../../core/formatting/chain_day.dart';
import '../../providers/chain_clock_provider.dart';
import '../../providers/member_names_provider.dart';
import '../../providers/policy_provider.dart';
import '../payments/payment_acts.dart' show proposeAct;
import '../payments/payment_page.dart'
    show WaitPill, backAfterSent, kHeldWithIt, publicLine;
import '../payments/payment_page_model.dart';
import '../payments/payee_words.dart';
import '../payments/payment_widgets.dart';
import 'paid_before_list.dart';
import 'payment_drafts.dart';
import '../signers/join_change_screen.dart' show NotASignerYet, notASignerYet;
import '../../core/config/lightwalletd_presets.dart';
import '../../providers/endpoints_provider.dart';
import '../../core/config/network_config.dart';
import '../../core/errors/zafe_error_copy.dart';
import '../../core/formatting/member_label.dart';
import '../../core/formatting/zec_amount.dart';
import '../../core/layout/mobile/app_mobile_sheet.dart';
import '../../core/layout/mobile/mobile_top_nav.dart';
import '../../core/layout/mobile/zafe_screen.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/action_button.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/app_tappable.dart';
import '../../core/widgets/decimal_amount_input_formatter.dart';
import '../../core/widgets/mobile/mobile_address_verify_sheet.dart';
import '../../core/widgets/mobile/mobile_review_row.dart';
import '../../core/widgets/mobile/mobile_surface_card.dart';
import '../../core/widgets/mobile/zafe_detail.dart';
import '../../core/widgets/mobile/mobile_tx_fee_info_sheet.dart';
import '../../core/widgets/mobile_text_field.dart';
import '../../providers/privacy_mode_provider.dart';
import '../../providers/proposals_provider.dart';
import '../../core/privacy/amount_display.dart';
import '../../core/security/unlock_gate.dart';
import '../../providers/vault_address_provider.dart';
import '../../providers/vault_names_provider.dart';
import '../../providers/vault_provider.dart';
import '../home/server_trust.dart' show hiddenActivityProvider;
import '../payments/payment_page.dart' show HiddenActivityCard;
import '../../desktop/desk_payment.dart' show DeskHiddenActivity;
import '../relay_move/relay_move_screen.dart' show PaymentsResumeLine;
import '../../rust/api/payees.dart' show PayeeCheck, PayeeStanding;
import '../../rust/api/payments.dart' as rust;
import '../../rust/api/error.dart' show ZafeError, ZafeErrorKind;
import '../../rust/api/vault_ops.dart' as rust;
import '../proposals/proposal_parts.dart' show RecipientsCard;
import '../../services/relaunch_guard.dart';
import 'recipients_csv.dart';
import '../scan/qr_scan_screen.dart' show ScannedRecipient;
import 'payment_link.dart' show LinkedDraft, PendingPaymentLink;
import '../../providers/linked_computers_provider.dart' show linkDraftsProvider;
import '../../core/security/desktop_secrets.dart' show isDesktopPlatform;
import '../../desktop/desk_dial.dart' show DeskTone;
import '../../desktop/desk_document.dart';
import '../../desktop/desk_search.dart';
import '../../desktop/desk_payment.dart' show DeskLookalikes, DeskPayeeLine;
import '../../desktop/desktop_dialog.dart';
import '../../desktop/desktop_kit.dart';
import '../../desktop/desktop_page.dart';
import '../../rust/api/link.dart' as rust_link;
import '../link/link_records.dart' show kLinkCodeElsewhere;

part '../../desktop/desk_compose.dart';

enum _Step { recipient, amount, review }

const kDraftExpiredMessage = 'It expired. Send it from your computer again.';

bool scanOpensRequest(ScannedRecipient scanned, {required int added}) =>
    added == 0 && scanned.hasAmount;

class SendPrefill {
  const SendPrefill({
    required this.payments,
    this.fromLink = false,
    this.draft,
  });
  final List<rust.PaymentInput> payments;

  final bool fromLink;

  final LinkedDraft? draft;
}

const kMaxRecipients = 50;
const kPayAfterChange = 'You can pay once the change of signers is done.';
const kCountsMessageFrom = 400;

String proposeLabel({required bool isHiding, required bool isDoubted}) =>
    isHiding
    ? '$kProposeAndApprove anyway'
    : isDoubted
    ? checkedIt(null, kProposeAndApprove)
    : kProposeAndApprove;

const kPaymentChanged = 'This payment changed';
const kProposeAndApprove = 'Propose and approve';
const kNoProposal = 'Couldn\'t create the proposal. Try again.';

String zecDecimal(BigInt zat) {
  final whole = zat ~/ BigInt.from(100000000);
  final frac = (zat % BigInt.from(100000000))
      .toString()
      .padLeft(8, '0')
      .replaceFirst(RegExp(r'0+$'), '');
  return frac.isEmpty ? '$whole' : '$whole.$frac';
}

class SendScreen extends ConsumerStatefulWidget {
  const SendScreen({super.key, this.prefill});

  final SendPrefill? prefill;

  @override
  ConsumerState<SendScreen> createState() => _SendScreenState();
}

class _SendScreenState extends ConsumerState<SendScreen> {
  var _step = _Step.recipient;
  final _address = TextEditingController();
  final _addressFocus = FocusNode();
  final _amount = TextEditingController();
  final _amountFocus = FocusNode();
  String _memo = '';
  rust.AddressCheck? _check;
  bool _busy = false;

  final List<rust.PaymentInput> _added = [];

  Timer? _deskSoon;
  String? _deskSettled;
  final _deskPropose = GlobalKey<DeskActionButtonState>();
  int? _deskAt;
  bool _deskFolded = false;
  String? _deskCameIn;
  String? _draftOf;

  String get _deskKey => [
    for (final p in _payments) '${p.address}|${p.amountZat}|${p.memo}',
  ].join(';');

  void _deskRefresh() {
    setState(() {});
    _deskSettle();
  }

  void _deskSettle() {
    _deskSoon?.cancel();
    if (!isDesktopPlatform || _deskKey == _deskSettled) return;
    _deskSoon = Timer(const Duration(milliseconds: 350), () {
      if (mounted) setState(() => _deskSettled = _deskKey);
    });
  }

  void _noteWriting() {
    ref
        .read(relaunchGuardProvider)
        .noteWriting(
          _added.isNotEmpty ||
              [_address.text, _amount.text, _memo].any((t) => t.isNotEmpty),
        );
    if (isDesktopPlatform) _deskKeep();
  }

  bool get _paysPublicly => _check?.isPublic ?? false;

  String get _sentMemo => _paysPublicly ? '' : _memo;

  void _deskSetMemo(String memo) {
    _memo = memo;
    _deskRefresh();
  }

  @override
  void initState() {
    super.initState();
    final prefill = widget.prefill;
    if (isDesktopPlatform) _deskOpenDraft();
    if (prefill != null && prefill.payments.isNotEmpty) {
      _added.addAll(prefill.payments.take(prefill.payments.length - 1));
      _edit(prefill.payments.last);
      final allValid = prefill.payments.every(
        (p) => rust
            .checkAddress(networkName: kZafeNetwork, address: p.address)
            .valid,
      );
      final complete = prefill.payments.every((p) => p.amountZat > BigInt.zero);
      if (allValid) _step = complete ? _Step.review : _Step.amount;
    }
    _address.addListener(_noteWriting);
    _amount.addListener(_noteWriting);
    if (isDesktopPlatform) {
      _addressFocus.addListener(_deskRefresh);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_deskFolded) _addressFocus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _reviewScroll.dispose();
    _quoteSoon?.cancel();
    _deskSoon?.cancel();
    _cancelSoon?.cancel();
    _address.dispose();
    _addressFocus.dispose();
    _amount.dispose();
    _amountFocus.dispose();
    super.dispose();
  }

  int _lastLength = 0;

  void _validateAddress() {
    final text = _address.text.trim();
    final pasted = _address.text.length - _lastLength > 1;
    _lastLength = _address.text.length;
    if (pasted && text.toLowerCase().startsWith('zcash:')) {
      final request = rust.parsePaymentRequest(
        networkName: kZafeNetwork,
        text: text,
      );
      if (request.problem.isEmpty) return _apply(request);
    }
    setState(
      () => _check = text.isEmpty
          ? null
          : rust_link.isLinkCode(text: text)
          ? const rust.AddressCheck(
              valid: false,
              isPublic: false,
              reason: kLinkCodeElsewhere,
            )
          : rust.checkAddress(networkName: kZafeNetwork, address: text),
    );
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim();
    if (text == null || text.isEmpty) return;
    if (text.toLowerCase().startsWith('zcash:')) {
      final request = rust.parsePaymentRequest(
        networkName: kZafeNetwork,
        text: text,
      );
      if (request.problem.isEmpty) return _apply(request);
    }
    _address.text = text;
    _validateAddress();
  }

  Future<void> _scan() async {
    final scanned = await context.push<ScannedRecipient>('/scan-recipient');
    if (scanned == null || !mounted) return;
    if (scanOpensRequest(scanned, added: _added.length)) {
      unawaited(
        context.push(
          '/payment-request',
          extra: PendingPaymentLink(scanned.raw, DateTime.now()),
        ),
      );
      return;
    }
    _apply(scanned.request);
  }

  void _apply(rust.ScannedRequest request) {
    final payments = request.payments;
    final room = kMaxRecipients - _added.length;
    if (payments.isEmpty || room <= 0) return;
    if (isDesktopPlatform) return unawaited(_deskApply(payments));
    setState(() {
      final take = payments.take(room).toList();
      for (final p in take.take(take.length - 1)) {
        _added.add(
          rust.PaymentInput(
            address: p.address,
            amountZat: p.amountZat,
            memo: p.memo,
          ),
        );
      }
      final last = take.last;
      _address.text = last.address;
      _amount.text = last.amountZat == BigInt.zero
          ? ''
          : zecDecimal(last.amountZat);
      _memo = last.memo;
      _validateAddress();
      final complete = take.every((p) => p.amountZat > BigInt.zero);
      _step = take.length > 1 && complete ? _Step.review : _Step.amount;
    });
  }

  BigInt? get _amountZat => rust.parseZec(text: _amount.text);

  rust.PaymentInput get _current => rust.PaymentInput(
    address: _address.text.trim(),
    amountZat: _amountZat ?? BigInt.zero,
    memo: _sentMemo,
  );

  List<rust.PaymentInput> get _payments =>
      isDesktopPlatform ? _deskPayments : [..._added, _current];

  BigInt get _addedTotal =>
      _added.fold(BigInt.zero, (sum, p) => sum + p.amountZat);

  void _edit(rust.PaymentInput p) {
    _address.text = p.address;
    _amount.text = p.amountZat == BigInt.zero ? '' : zecDecimal(p.amountZat);
    _memo = p.memo;
    _check = rust.checkAddress(networkName: kZafeNetwork, address: p.address);
  }

  void _addRecipient() {
    setState(() {
      _added.add(_current);
      _address.clear();
      _amount.clear();
      _memo = '';
      _check = null;
      _step = _Step.recipient;
    });
  }

  void _removeRecipient(int i) {
    setState(() {
      if (i < _added.length) {
        _added.removeAt(i);
      } else if (_added.isNotEmpty) {
        _edit(_added.removeLast());
      }
    });
  }

  Future<(String, String)?> _pickCsv(
    Future<void> Function(List<String> errors) fail,
  ) async {
    String name;
    List<int>? bytes;
    try {
      final file = await FilePicker.pickFile(dialogTitle: 'Import CSV');
      name = file?.name ?? '';
      bytes = await file?.readAsBytes();
    } catch (_) {
      if (mounted) await fail(['Couldn\'t open the file. Try again.']);
      return null;
    }
    if (bytes == null || !mounted) return null;
    if (bytes.length > 1024 * 1024) {
      await fail(['That file is too big for a list of recipients']);
      return null;
    }
    try {
      return (name, utf8.decode(bytes));
    } on FormatException {
      await fail(['That file isn\'t a CSV text file']);
      return null;
    }
  }

  RecipientsImport _readCsv(String text, {required int room}) =>
      parseRecipientsCsv(
        text,
        room: room,
        checkAddress: (a) =>
            rust.checkAddress(networkName: kZafeNetwork, address: a),
        parseAmount: (t) => rust.parseZec(text: t),
        memoLength: (m) => rust.memoLength(memo: m),
      );

  Future<void> _importCsv() async {
    Future<void> fail(List<String> errors) => showAppMobileSheet<void>(
      context: context,
      builder: (_) => _CsvErrorsSheet(errors: errors),
    );
    final picked = await _pickCsv(fail);
    if (picked == null) return;
    final onReview = _step == _Step.review;
    final keep = onReview ? _payments : List.of(_added);
    final result = _readCsv(picked.$2, room: kMaxRecipients - keep.length);
    if (!result.ok) return fail(result.errors);
    final all = [...keep, ...result.payments];
    setState(() {
      _added
        ..clear()
        ..addAll(all.take(all.length - 1));
      _edit(all.last);
      _step = _Step.review;
    });
  }

  BigInt get _spendable =>
      ref.read(vaultProvider).balance?.spendableZat ?? BigInt.zero;

  BigInt get _held => ref.read(vaultProvider).balance?.heldZat ?? BigInt.zero;

  String get _title => switch (_step) {
    _Step.recipient => 'Who to pay',
    _Step.amount => 'How much',
    _Step.review => 'Review payment',
  };

  void _back() {
    switch (_step) {
      case _Step.recipient when _added.isNotEmpty:
        setState(() {
          _edit(_added.removeLast());
          _step = _Step.review;
        });
      case _Step.recipient:
        context.pop();
      case _Step.amount:
        setState(() => _step = _Step.recipient);
      case _Step.review:
        setState(() => _step = _Step.amount);
    }
  }

  String? get _vaultKey => ref.read(vaultProvider).vaultKey;

  void _followVault() {
    ref.watch(vaultAddressProvider);
    ref.watch(proposalsProvider.select((p) => p.payees));
    ref.listen(vaultProvider.select((v) => v.vaultKey), (_, _) {
      setState(() {
        _typedQuote = null;
        _typedFor = null;
      });
      if (_step == _Step.amount) _quoteTyped();
    });
  }

  List<PayeeCheck> _checksOf(List<String> addresses) =>
      payeeChecks(ref.read(proposalsProvider).payees, addresses);

  bool _isOwn(String address) {
    final own = ref.read(vaultAddressProvider).value;
    if (own != null && isSamePayee(own, address)) return true;
    final known = _checksOf([address]).firstOrNull?.known;
    return known?.standing == PayeeStanding.ours;
  }

  List<LookalikeWarning> _lookalikes(List<String> addresses) =>
      lookalikeWarnings(
        _checksOf(addresses),
        body: askBeforeProposing(),
        describe: _describe,
      );

  String _describe(String id) {
    final other = _known(id);
    if (other == null) return 'another payment';
    final me = ref.read(vaultProvider).myKeyHex;
    final owner = other.author == me
        ? 'your'
        : "${memberLabel(other.author, me: me, names: ref.read(signerNamesProvider))}'s";
    return ref.read(privacyModeProvider)
        ? '$owner payment'
        : '$owner ${zecText(other.totalZat)}';
  }

  bool _proposing = false;

  Future<void> _propose() async {
    if (_proposing) return;
    _proposing = true;
    try {
      await _proposeOnce();
    } finally {
      _proposing = false;
    }
  }

  rust.PaymentQuote? _shownBefore;

  Future<Proposed> _proposeAsShown(
    List<rust.PaymentInput> payments,
    rust.PaymentQuote shown,
  ) async {
    try {
      return await ref
          .read(proposalsProvider.notifier)
          .proposePayment(payments, quote: shown);
    } on ZafeError catch (e) {
      final hasChanged = e.kind == ZafeErrorKind.quoteChanged;
      if (!hasChanged && e.blockingPayment == null) rethrow;
      _quoteFor = null;
      if (mounted) {
        setState(() => _shownBefore = hasChanged ? shown : null);
        if (hasChanged && !isDesktopPlatform) {
          unawaited(_showWhatChanged(payments));
        }
      }
      throw const ActionCancelled();
    }
  }

  final _reviewScroll = ScrollController();

  Future<void> _showWhatChanged(List<rust.PaymentInput> payments) async {
    try {
      await _quoteOf(payments);
    } catch (_) {
      return;
    }
    for (var i = 0; i < 2; i++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !_reviewScroll.hasClients) return;
      final end = _reviewScroll.position.maxScrollExtent;
      if (_reviewScroll.offset < end) _reviewScroll.jumpTo(end);
    }
  }

  void _refuseOwn() {
    if (_payments.any((p) => _isOwn(p.address))) {
      throw const UserFacingError(
        'This payment goes to the vault\'s own address. Pick another recipient.',
      );
    }
  }

  String? get _from {
    final vault = ref.read(vaultProvider);
    return vault.vaults.length < 2
        ? null
        : ref.read(activeVaultNameProvider) ?? vault.summary?.name;
  }

  Future<void> _proposeOnce() async {
    _refuseOwn();
    final reviewed = _vaultKey;
    final payments = _payments;
    final shown = await _quoteOf(payments);
    if (!mounted) throw const ActionCancelled();
    if (!await confirmUnlock(
      context,
      ref,
      reason: _from == null
          ? 'Propose and approve this payment'
          : 'Propose and approve this payment from $_from',
      action: 'Propose',
      act: proposeAct(payments, shown, ref.read(chainClockProvider)),
    )) {
      throw const ActionCancelled();
    }
    if (_vaultKey != reviewed) {
      throw const UserFacingError(
        'The vault\'s signers changed. Check this payment again.',
      );
    }
    _refuseOwn();
    if (widget.prefill?.draft?.expired(DateTime.now()) ?? false) {
      throw const UserFacingError(kDraftExpiredMessage);
    }
    final giveBack = _deskTakeDraft();
    setState(() => _busy = true);
    try {
      final proposed = await _proposeAsShown(payments, shown).catchError((
        Object e,
      ) {
        giveBack();
        throw e;
      });
      if (widget.prefill?.draft case final draft?) {
        unawaited(
          ref
              .read(linkDraftsProvider.notifier)
              .clear(
                draft.vaultId,
                id: draft.id,
                cursor: draft.cursor,
                expiresAt: draft.expiresAt,
              ),
        );
      }
      if (!mounted) return;
      context.pushReplacement(
        '/proposal/${proposed.id}${proposed.isEarlier ? '?again=1' : ''}',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    _followVault();
    _noteWriting();
    if (isDesktopPlatform) {
      return _desk();
    }
    if (notASignerYet(ref)) {
      return const NotASignerYet(title: 'New payment', body: kPayAfterChange);
    }
    final colors = context.colors;
    ref.watch(
      vaultProvider.select(
        (v) => (v.balance?.spendableZat, v.balance?.heldZat),
      ),
    );
    return PopScope(
      canPop: _step == _Step.recipient && _added.isEmpty && !_busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_busy) _back();
      },
      child: Scaffold(
        backgroundColor: colors.background.window,
        resizeToAvoidBottomInset: true,
        body: SafeArea(
          child: Column(
            children: [
              MobileTopNav.back(
                title: _title,
                titleMaxLines: MediaQuery.textScalerOf(context).scale(10) > 13
                    ? 2
                    : 1,
                height: MediaQuery.textScalerOf(context).scale(10) > 13
                    ? kMobileTopNavHeight + 60
                    : kMobileTopNavHeight,
                onBack: _busy ? null : _back,
              ),
              const PaymentsResumeLine(),
              Expanded(
                child: switch (_step) {
                  _Step.recipient => _recipientStep(),
                  _Step.amount => _amountStep(),
                  _Step.review => _reviewStep(),
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _recipientStep() {
    final colors = context.colors;
    final check = _check;
    final own = check?.valid == true && _isOwn(_address.text);
    final invalid = own || (check != null && !check.valid);
    final filled = _address.text.trim().isNotEmpty;
    return LayoutBuilder(
      builder: (context, box) {
        final cramped =
            box.maxHeight < (ZafeScreen.largeText(context) ? 420 : 320);
        final gutter = cramped ? 0.0 : 16.0;
        final extras = <Widget>[
          Padding(
            padding: EdgeInsets.fromLTRB(gutter, 0, gutter, AppSpacing.s),
            child: AppButton(
              expand: true,
              variant: AppButtonVariant.secondary,
              leading: const AppIcon(AppIcons.qr, size: 20),
              onPressed: _scan,
              child: const Text('Scan QR code'),
            ),
          ),
          if (_added.length < kMaxRecipients - 1)
            Padding(
              padding: EdgeInsets.fromLTRB(gutter, 0, gutter, AppSpacing.s),
              child: AppButton(
                expand: true,
                variant: AppButtonVariant.ghost,
                leading: const AppIcon(AppIcons.importWallet, size: 20),
                onPressed: _importCsv,
                child: const Text('Import recipients from CSV'),
              ),
            ),
        ];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                children: [
                  MobileTextField(
                    controller: _address,
                    focusNode: _addressFocus,
                    hintText: 'Zcash address',
                    onChanged: (_) => _validateAddress(),
                    restingBorderColor: invalid
                        ? colors.border.destructive
                        : null,
                    leading: AppIcon(
                      AppIcons.plane,
                      size: 20,
                      color: filled ? colors.icon.accent : colors.icon.regular,
                    ),
                    trailing: _Pill(
                      label: filled ? 'Clear' : 'Paste',
                      onTap: filled
                          ? () {
                              _address.clear();
                              _validateAddress();
                            }
                          : _paste,
                    ),
                  ),
                  if (invalid)
                    Padding(
                      padding: const EdgeInsets.only(
                        top: AppSpacing.xs,
                        left: AppSpacing.xxs,
                      ),
                      child: Text(
                        own
                            ? 'This is the vault\'s own address. Enter a recipient.'
                            : check!.reason,
                        style: AppTypography.labelLarge.copyWith(
                          color: colors.text.destructive,
                        ),
                      ),
                    ),
                  if (check?.valid == true && !own)
                    ..._typedPayee(_address.text.trim()),
                  if (!filled)
                    PaidBeforeList(
                      known: [
                        for (final k in paidBefore(
                          ref.watch(proposalsProvider).items,
                          ref.watch(proposalsProvider).earlierPayments,
                        ))
                          if (!_isOwn(k.address) &&
                              !_added.any(
                                (a) => isSamePayee(a.address, k.address),
                              ))
                            k,
                      ],
                      onPick: (address) {
                        _address.text = address;
                        _validateAddress();
                      },
                    ),
                  if (cramped) ...[
                    const SizedBox(height: AppSpacing.md),
                    ...extras,
                  ],
                ],
              ),
            ),
            if (!cramped) ...extras,
            _Cta(
              label: 'Continue',
              onPressed: check?.valid == true && !own
                  ? () => setState(() => _step = _Step.amount)
                  : null,
            ),
          ],
        );
      },
    );
  }

  List<Widget> _typedPayee(String address) {
    final lookalikes = _lookalikes([address]);
    return [
      if (_payeesOf([address], lookalikes).firstLine case final line?)
        Padding(
          padding: const EdgeInsets.only(
            top: AppSpacing.xs,
            left: AppSpacing.xxs,
          ),
          child: Text(
            line,
            style: AppTypography.labelLarge.copyWith(
              color: context.colors.text.warning,
            ),
          ),
        ),
      for (final warning in lookalikes)
        Padding(
          padding: const EdgeInsets.only(top: AppSpacing.s),
          child: LookalikeCard(warning),
        ),
    ];
  }

  Widget _amountStep() {
    final colors = context.colors;
    final amount = _amountZat;
    final tooMuch = amount != null && _addedTotal + amount > _spendable;
    final memoLen = rust.memoLength(memo: _sentMemo);
    final clock = ref.watch(chainClockProvider);
    final policy = ref.watch(policyProvider).value?.now;
    final counted = ref.watch(policyProvider).value?.countedZat ?? BigInt.zero;
    final waitsAt = tooMuch ? null : _typedQuote?.sendsAtHeight;
    final label = tooMuch
        ? 'Not enough $kZcashDefaultCurrencyTicker'
        : 'Review';
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Row(
                  children: [
                    const ZecCoin(),
                    const SizedBox(width: AppSpacing.xs),
                    Expanded(
                      child: Text(
                        '${amountWithTicker(ZecAmount.fromZatoshi(_spendable - _addedTotal).balance.amountText, hide: ref.watch(privacyModeProvider))} to spend now',
                        style: AppTypography.labelLarge.copyWith(
                          color: colors.text.accent,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (_held > BigInt.zero) ...[
                const SizedBox(height: AppSpacing.xs),
                Text(
                  ref.watch(privacyModeProvider)
                      ? kRestLocked
                      : _heldLine(clock) ?? kRestLocked,
                  style: AppTypography.bodySmall.copyWith(
                    color: colors.text.secondary,
                  ),
                ),
              ],
              if (policy != null &&
                  waitsAt == null &&
                  !ref.watch(privacyModeProvider)) ...[
                const SizedBox(height: AppSpacing.xs),
                Text(
                  limitLeft(policy, counted + _addedTotal),
                  style: AppTypography.bodySmall.copyWith(
                    color: colors.text.secondary,
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.md),
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 64),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    IntrinsicWidth(
                      child: TextField(
                        controller: _amount,
                        focusNode: _amountFocus,
                        autofocus: true,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        inputFormatters: [
                          DecimalAmountInputFormatter(
                            maxFractionDigits: 8,
                            maxLength: 17,
                          ),
                        ],
                        onChanged: (_) {
                          setState(() {});
                          _quoteTyped();
                        },
                        textAlign: TextAlign.end,
                        cursorColor: colors.text.accent,
                        style: AppTypography.hero.copyWith(
                          color: tooMuch
                              ? colors.text.destructive
                              : colors.text.accent,
                        ),
                        decoration: InputDecoration(
                          border: InputBorder.none,
                          isCollapsed: true,
                          hintText: '0',
                          hintStyle: AppTypography.hero.copyWith(
                            color: colors.text.disabled,
                          ),
                        ),
                      ),
                    ),
                    Text(
                      ' $kZcashDefaultCurrencyTicker',
                      style: AppTypography.heroTicker.copyWith(
                        color: colors.text.value,
                      ),
                    ),
                  ],
                ),
              ),
              AnimatedSize(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: waitsAt == null
                    ? const SizedBox(width: double.infinity)
                    : Padding(
                        padding: const EdgeInsets.only(top: AppSpacing.xs),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            WaitPill(_waitsUntil(clock, waitsAt)),
                            if (policy != null) ...[
                              const SizedBox(height: AppSpacing.xs),
                              PageNote(
                                limitReason(
                                  _addedTotal + amount!,
                                  counted,
                                  policy,
                                  fallback: policyLine(policy),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                'Sending to',
                style: AppTypography.labelMedium.copyWith(
                  color: colors.text.secondary,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              _AddressRow(
                address: _address.text.trim(),
                isPublic: _paysPublicly,
              ),
              if (!_paysPublicly) ...[
                const SizedBox(height: AppSpacing.s),
                AppTappable(
                  onTap: _editMemo,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44),
                    child: Row(
                      children: [
                        AppIcon(
                          AppIcons.edit,
                          size: 20,
                          color: colors.icon.regular,
                        ),
                        const SizedBox(width: AppSpacing.xs),
                        Expanded(
                          child: Text(
                            _memo.isEmpty
                                ? 'Add short encrypted message'
                                : _memo,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.labelLarge.copyWith(
                              color: colors.text.primary,
                            ),
                          ),
                        ),
                        if (memoLen > kCountsMessageFrom)
                          Text(
                            '$memoLen/512',
                            style: AppTypography.labelMedium.copyWith(
                              color: colors.text.muted,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        _Cta(
          label: label,
          onPressed: amount != null && amount > BigInt.zero && !tooMuch
              ? () {
                  FocusScope.of(context).unfocus();
                  setState(() => _step = _Step.review);
                }
              : null,
        ),
      ],
    );
  }

  Future<void> _editMemo() async {
    final result = await showAppMobileSheet<String>(
      context: context,
      builder: (sheetContext) => _MemoSheet(initial: _memo),
    );
    if (result != null) setState(() => _memo = result);
  }

  Future<rust.PaymentQuote>? _quote;
  String? _quoteFor;

  Future<rust.PaymentQuote> _quoteOf(List<rust.PaymentInput> payments) {
    final key = [
      _vaultKey,
      for (final p in payments) '${p.address}|${p.amountZat}|${p.memo}',
    ].join(';');
    if (key != _quoteFor || _quote == null) {
      if (key != _shownBeforeFor) _shownBefore = null;
      _shownBeforeFor = key;
      _quoteFor = key;
      final asked = ref.read(proposalsProvider.notifier).quote(payments);
      _quote = asked;
      _watchCancel(asked);
    }
    return _quote!;
  }

  String? _shownBeforeFor;

  static const _cancelCheck = Duration(seconds: 10);
  Timer? _cancelSoon;

  void _watchCancel(Future<rust.PaymentQuote> asked) {
    _cancelSoon?.cancel();
    void later() => _cancelSoon = Timer(_cancelCheck, () {
      if (mounted) setState(() => _quoteFor = null);
    });
    unawaited(
      asked.then(
        (quote) {
          if (!mounted || !identical(asked, _quote)) return;
          _isWaitingForCancel = quote.cancelFirst != null;
          if (_isWaitingForCancel) later();
        },
        onError: (Object _) {
          if (mounted && identical(asked, _quote) && _isWaitingForCancel) {
            later();
          }
        },
      ),
    );
  }

  bool _isWaitingForCancel = false;

  Future<BigInt> _feeOf(List<rust.PaymentInput> payments) =>
      _quoteOf(payments).then((quote) => quote.feeZat);

  Timer? _quoteSoon;
  rust.PaymentQuote? _typedQuote;
  String? _typedFor;
  String? _typedWanted;

  void _quoteTyped() {
    _quoteSoon?.cancel();
    final amount = _amountZat;
    if (amount == null ||
        amount == BigInt.zero ||
        _addedTotal + amount > _spendable) {
      if (_typedQuote != null) setState(() => _typedQuote = null);
      _typedFor = null;
      _typedWanted = null;
      return;
    }
    final payments = _payments;
    final key = [
      _vaultKey,
      for (final p in payments) '${p.address}|${p.amountZat}',
    ].join(';');
    if (key == _typedFor) return;
    _typedWanted = key;
    _quoteSoon = Timer(const Duration(milliseconds: 350), () async {
      try {
        final quote = await ref
            .read(proposalsProvider.notifier)
            .quote(payments);
        if (!mounted || _typedWanted != key) return;
        _typedFor = key;
        setState(() => _typedQuote = quote);
      } catch (_) {
        if (mounted && _typedWanted == key) setState(() => _typedQuote = null);
      }
    });
  }

  rust.ProposalInfo? get _holder {
    rust.ProposalInfo? found;
    final proposals = ref.read(proposalsProvider);
    for (final p in proposals.items) {
      if (p.isAtTheOldAddress) continue;
      final live =
          p.stage == rust.ProposalStage.open ||
          p.stage == rust.ProposalStage.waiting ||
          p.stage == rust.ProposalStage.approved ||
          p.stage == rust.ProposalStage.cancelling;
      if (live &&
          p.holdsZat > BigInt.zero &&
          (found == null || p.holdsZat > found.holdsZat)) {
        found = p;
      }
    }
    return found;
  }

  String? _heldLine(ChainClock? clock) {
    final p = _holder;
    if (p == null || p.holdsZat < _held) return null;
    final at = p.sendsAtHeight;
    final state = switch (p.stage) {
      rust.ProposalStage.open => 'that isn\'t approved yet',
      rust.ProposalStage.waiting when at != null && clock != null =>
        'that goes out ${clock.day(at)}',
      rust.ProposalStage.waiting => 'that waits to go out',
      rust.ProposalStage.cancelling => 'that is being cancelled',
      _ => 'that is ready to send',
    };
    final leaves =
        p.stage != rust.ProposalStage.open &&
        p.stage != rust.ProposalStage.cancelling;
    final rest = leaves && p.holdsZat > p.totalZat
        ? ' The rest comes back after.'
        : '';
    return '${zecText(p.holdsZat)} is held for a payment of ${zecText(p.totalZat)} $state.$rest';
  }

  rust.ProposalInfo? _known(String id) => ref.read(proposalsProvider).byId(id);

  (String, String) _cancelFirstWords(
    String first,
    List<rust.PaymentInput> payments, {
    int? maySendTwiceUntil,
  }) {
    if (maySendTwiceUntil != null) {
      return (
        '${_describe(first)} may still go out',
        waitsForTheFirst(
          ref.read(chainClockProvider),
          maySendTwiceUntil,
          asksASecond:
              secondServerFor(ref.read(endpointsProvider).lightwalletdUrl) !=
              null,
        ),
      );
    }
    final blocking = _known(first);
    final same =
        blocking != null &&
        blocking.payments.any(
          (x) => payments.any((y) => isSamePayee(y.address, x.address)),
        );
    final needsAnother =
        blocking != null && blocking.cancelSigners.length < blocking.threshold;
    return (
      'Waiting for a cancel to confirm',
      [
        same
            ? 'The payment being cancelled pays the same address.'
            : 'The payment being cancelled holds this money.',
        needsAnother
            ? 'It needs another signer\'s device first.'
            : 'That $kCancelUsually.',
        'You can propose this right after.',
      ].join(' '),
    );
  }

  String _waitsUntil(ChainClock? clock, int height) => clock == null
      ? 'Waits before it goes out'
      : 'Waits until ${clock.day(height)}';

  (String, String) _rivalWords(String rival) => (
    'Only one can go out: this or ${_describe(rival)}',
    'Whichever goes out first wins, and the other must be proposed again.',
  );

  PayeeLines _payeesOf(
    List<String> addresses,
    List<LookalikeWarning> lookalikes,
  ) {
    final proposals = ref.watch(proposalsProvider);
    return PayeeLines.to(
      addresses,
      all: proposals.items,
      earlier: proposals.earlierPayments,
      checks: _checksOf(addresses),
      lookalikes: lookalikes,
    );
  }

  rust.ProposalInfo? _twinOf(List<rust.PaymentInput> payments) => recentTwin(
    ref.watch(proposalsProvider).items,
    payments,
    now: ref.read(nowProvider)(),
  );

  String _twinLine(rust.ProposalInfo twin) =>
      'You proposed this same payment on ${momentOfSeconds(twin.createdAt)}';

  Widget _changedCard(String changes, {required bool isPinned}) {
    final card = AlertCard(kPaymentChanged, body: changes);
    return isPinned ? card : MustSee(what: changes, child: card);
  }

  Widget _reviewStep() {
    final colors = context.colors;
    final summary = ref.watch(vaultProvider).summary!;
    final payments = _payments;
    final quoting = _quoteOf(payments);
    final fee = _feeOf(payments);
    final clock = ref.watch(chainClockProvider);
    final policy = ref.watch(policyProvider).value?.now;
    final counted = ref.watch(policyProvider).value?.countedZat ?? BigInt.zero;
    ref.watch(proposalsProvider);
    final total = payments.fold(BigInt.zero, (sum, p) => sum + p.amountZat);
    final amount = ZecAmount.fromZatoshi(total).receipt;
    final address = payments.first.address;
    final batch = payments.length > 1;
    final lookalikes = _lookalikes([for (final p in payments) p.address]);
    final payees = _payeesOf([for (final p in payments) p.address], lookalikes);
    final before = _shownBefore;
    final isHiding = ref.watch(hiddenActivityProvider) != null;
    List<Widget> buttonsIn({required bool isPinned}) => <Widget>[
      if (before != null)
        FutureBuilder<rust.PaymentQuote>(
          future: quoting,
          builder: (context, snap) => !snap.hasData
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.s),
                  child: _changedCard(
                    quoteChanges(before, snap.data!, clock).join(' '),
                    isPinned: isPinned,
                  ),
                ),
        ),
      FutureBuilder<rust.PaymentQuote>(
        future: quoting,
        builder: (context, snap) => ActionButton(
          label: proposeLabel(
            isHiding: isHiding,
            isDoubted: lookalikes.isNotEmpty,
          ),
          variant: isHiding || lookalikes.isNotEmpty
              ? AppButtonVariant.secondary
              : AppButtonVariant.primary,
          afterSeen: true,
          busyLabel: 'Building transaction...',
          icon: AppIcons.plane,
          errorFallback: kNoProposal,
          enabled: snap.hasData && snap.data!.cancelFirst == null,
          onPressed: _propose,
        ),
      ),
    ];
    final large = MediaQuery.textScalerOf(context).scale(10) > 13;
    return LayoutBuilder(
      key: ValueKey(_vaultKey),
      builder: (context, box) {
        final pinned = !large && box.maxHeight >= ZafeScreen.pinBottomHeight;
        return SeenGate(
          child: Column(
            children: [
              Expanded(
                child: ListView(
                  controller: _reviewScroll,
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const HiddenActivityCard(),
                        const ReadingLine(),
                        PaymentHero(
                          label: widget.prefill?.draft != null
                              ? widget.prefill!.draft!.from
                              : widget.prefill?.fromLink ?? false
                              ? (batch
                                    ? 'Batch payment request'
                                    : 'Payment request')
                              : (batch ? 'New batch payment' : 'New payment'),
                          amountText: amount.amountText,
                          chip: PayeeChip(
                            address: address,
                            recipients: payments.length,
                            onCard: true,
                            full: true,
                            firstPayment: payees.firstLine,
                            isPublic: batch
                                ? null
                                : rust
                                      .checkAddress(
                                        networkName: kZafeNetwork,
                                        address: address,
                                      )
                                      .isPublic,
                            onTap: () => showMobileAddressVerifySheet(
                              context,
                              title: 'Full address',
                              address: address,
                            ),
                          ),
                        ),
                        if (_twinOf(payments) case final twin?)
                          Padding(
                            padding: const EdgeInsets.only(top: AppSpacing.s),
                            child: AlertCard(
                              _twinLine(twin),
                              onTap: () => unawaited(
                                context.push('/proposal/${twin.id}'),
                              ),
                            ),
                          ),
                        for (final warning in lookalikes)
                          Padding(
                            padding: const EdgeInsets.only(top: AppSpacing.s),
                            child: LookalikeCard(warning),
                          ),
                        if (!batch && payments.first.memo.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: AppSpacing.sm),
                            child: PaymentMessage(payments.first.memo),
                          ),
                        if (batch) ...[
                          const SizedBox(height: AppSpacing.md),
                          RecipientsCard.fromInputs(
                            payments,
                            inFull: true,
                            newPayees: payees.isNew,
                            lookalikes: {
                              for (final w in lookalikes) w.position,
                            },
                            onRemove: _busy ? null : _removeRecipient,
                          ),
                        ],
                        FutureBuilder<rust.PaymentQuote>(
                          future: quoting,
                          builder: (context, snap) {
                            final quote = snap.data;
                            if (quote == null) return const SizedBox.shrink();
                            final first = quote.cancelFirst;
                            if (first != null) {
                              final (title, body) = _cancelFirstWords(
                                first,
                                payments,
                                maySendTwiceUntil: quote.maySendTwiceUntil,
                              );
                              return Padding(
                                padding: const EdgeInsets.only(
                                  top: AppSpacing.s,
                                ),
                                child: AlertCard(
                                  title,
                                  body: body,
                                  onTap: _known(first) == null
                                      ? null
                                      : () => context.push('/proposal/$first'),
                                ),
                              );
                            }
                            final at = quote.sendsAtHeight;
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (at != null)
                                  Padding(
                                    padding: const EdgeInsets.only(
                                      top: AppSpacing.s,
                                    ),
                                    child: MustSee(
                                      what: at,
                                      child: InfoStrip(
                                        _waitsUntil(clock, at),
                                        body: [
                                          if (policy != null)
                                            limitReason(
                                              total,
                                              counted,
                                              policy,
                                              fallback: policyLine(policy),
                                            ),
                                          '$kAnyCanCancel $kCancelTakes',
                                        ].join(' '),
                                      ),
                                    ),
                                  ),
                                if (quote.competesWith.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(
                                      top: AppSpacing.s,
                                    ),
                                    child: MustSee(
                                      what: quote.competesWith.first,
                                      child: InfoStrip(
                                        _rivalWords(
                                          quote.competesWith.first,
                                        ).$1,
                                        body: _rivalWords(
                                          quote.competesWith.first,
                                        ).$2,
                                        icon: AppIcons.warningCircle,
                                      ),
                                    ),
                                  ),
                              ],
                            );
                          },
                        ),
                        const SizedBox(height: AppSpacing.lg),
                        MobileSurfaceCard(
                          cornerRadius: AppRadii.large,
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.sm,
                            vertical: AppSpacing.md,
                          ),
                          child: Column(
                            children: [
                              FutureBuilder<rust.PaymentQuote>(
                                future: quoting,
                                builder: (context, snap) {
                                  final by = snap.data?.approveByHeight;
                                  if (by == null || clock == null) {
                                    return const SizedBox.shrink();
                                  }
                                  return Column(
                                    children: [
                                      DetailRow(
                                        label: 'Approve by',
                                        value: clock.day(by),
                                      ),
                                      const DetailDivider(),
                                    ],
                                  );
                                },
                              ),
                              if (_from case final from?) ...[
                                DetailRow(label: 'From', value: from),
                                const DetailDivider(),
                              ],
                              DetailRow(
                                label: 'Approvals',
                                value:
                                    '${summary.threshold} of ${summary.members.length} signers',
                              ),
                              const DetailDivider(),
                              FutureBuilder<BigInt>(
                                future: fee,
                                builder: (context, snap) => DetailRow(
                                  label: 'Network fee',
                                  value: snap.hasData
                                      ? amountWithTicker(
                                          ZecAmount.fromZatoshi(
                                            snap.data!,
                                          ).fee.amountText,
                                          hide: false,
                                        )
                                      : snap.hasError
                                      ? 'Unavailable'
                                      : '…',
                                  trailing: AppTappable(
                                    onTap: () =>
                                        showMobileTxFeeInfoSheet(context),
                                    semanticsLabel: 'About the network fee',
                                    child: AppIcon(
                                      AppIcons.help,
                                      size: 20,
                                      color: colors.icon.muted,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        FutureBuilder<BigInt>(
                          future: fee,
                          builder: (context, snap) => snap.hasError
                              ? Padding(
                                  padding: const EdgeInsets.only(
                                    top: AppSpacing.sm,
                                  ),
                                  child: Text(
                                    zafeErrorMessage(
                                      snap.error!,
                                      fallback: 'Couldn\'t work out the fee.',
                                    ),
                                    style: AppTypography.bodySmall.copyWith(
                                      color: colors.text.warning,
                                    ),
                                  ),
                                )
                              : const SizedBox.shrink(),
                        ),
                        const SizedBox(height: AppSpacing.s),
                        AppButton(
                          expand: true,
                          variant: AppButtonVariant.secondary,
                          leading: const AppIcon(AppIcons.plus, size: 20),
                          onPressed: _busy || payments.length >= kMaxRecipients
                              ? null
                              : _addRecipient,
                          child: Text(
                            payments.length >= kMaxRecipients
                                ? '$kMaxRecipients recipients at most'
                                : 'Add another recipient',
                          ),
                        ),
                        if (!pinned) ...[
                          const SizedBox(height: AppSpacing.lg),
                          ...buttonsIn(isPinned: false),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              if (pinned)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: buttonsIn(isPinned: true),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _Cta extends StatelessWidget {
  const _Cta({required this.label, required this.onPressed});
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
    child: SizedBox(
      width: double.infinity,
      child: AppButton(expand: true, onPressed: onPressed, child: Text(label)),
    ),
  );
}

class _Pill extends StatelessWidget {
  const _Pill({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return AppTappable(
      onTap: onTap,
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: colors.background.neutralSubtleOpacity,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          label,
          style: AppTypography.labelLarge.copyWith(color: colors.text.accent),
        ),
      ),
    );
  }
}

class _AddressRow extends StatelessWidget {
  const _AddressRow({required this.address, required this.isPublic});
  final String address;
  final bool isPublic;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 68),
      child: Row(
        children: [
          MobileReviewIconBadge(
            child: AppIcon(
              AppIcons.wallet,
              size: 20,
              color: colors.icon.regular,
            ),
          ),
          const SizedBox(width: AppSpacing.s),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isPublic ? 'Public address' : 'Shielded address',
                  style: AppTypography.labelLarge.copyWith(
                    color: colors.text.accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: AppSpacing.xxs),
                Text(
                  compactAddress(address),
                  style: AppTypography.labelMedium.copyWith(
                    color: colors.text.secondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CsvErrorsSheet extends StatelessWidget {
  const _CsvErrorsSheet({required this.errors});
  final List<String> errors;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 24, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Couldn\'t import this file',
              style: AppTypography.bodyLarge.copyWith(
                color: colors.text.accent,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Nothing was added. Fix these rows and try again. Format: address,amount,memo (amount in $kZcashDefaultCurrencyTicker, memo optional).',
              style: AppTypography.bodySmall.copyWith(
                color: colors.text.secondary,
              ),
            ),
            const SizedBox(height: AppSpacing.s),
            for (final e in errors)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.xxs),
                child: Text(
                  e,
                  style: AppTypography.labelLarge.copyWith(
                    color: colors.text.destructive,
                  ),
                ),
              ),
            const SizedBox(height: AppSpacing.md),
            AppButton(
              expand: true,
              variant: AppButtonVariant.secondary,
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('OK'),
            ),
          ],
        ),
      ),
    );
  }
}

class _MemoSheet extends StatefulWidget {
  const _MemoSheet({required this.initial});
  final String initial;

  @override
  State<_MemoSheet> createState() => _MemoSheetState();
}

class _MemoSheetState extends State<_MemoSheet> {
  late final _text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final len = rust.memoLength(memo: _text.text);
    final tooLong = len > 512;
    return SingleChildScrollView(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          24,
          16,
          16 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Message',
                    style: AppTypography.bodyLarge.copyWith(
                      color: colors.text.accent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (len > kCountsMessageFrom)
                  Text(
                    '$len/512',
                    style: AppTypography.labelMedium.copyWith(
                      color: tooLong
                          ? colors.text.destructive
                          : colors.text.muted,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.s),
            Container(
              height: 148,
              padding: const EdgeInsets.all(AppSpacing.s),
              decoration: BoxDecoration(
                color: colors.background.ground,
                borderRadius: BorderRadius.circular(12),
              ),
              child: TextField(
                controller: _text,
                autofocus: true,
                maxLines: null,
                expands: true,
                onChanged: (_) => setState(() {}),
                style: AppTypography.bodyMedium.copyWith(
                  color: colors.text.primary,
                ),
                decoration: InputDecoration(
                  border: InputBorder.none,
                  isCollapsed: true,
                  hintText:
                      'Only the recipient and this vault\'s signers can read this',
                  hintStyle: AppTypography.bodyMedium.copyWith(
                    color: colors.text.disabled,
                  ),
                ),
              ),
            ),
            if (tooLong)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: Text(
                  'Message is too long',
                  style: AppTypography.labelLarge.copyWith(
                    color: colors.text.destructive,
                  ),
                ),
              ),
            const SizedBox(height: AppSpacing.md),
            AppButton(
              expand: true,
              onPressed: tooLong
                  ? null
                  : () => Navigator.of(context).pop(_text.text.trim()),
              child: const Text('Save message'),
            ),
            const SizedBox(height: AppSpacing.xs),
            AppButton(
              expand: true,
              variant: AppButtonVariant.ghost,
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
          ],
        ),
      ),
    );
  }
}
