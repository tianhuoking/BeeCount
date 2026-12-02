import 'package:beecount_business_ui/beecount_business_ui.dart';
import 'package:beecount_ui/beecount_ui.dart';
import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../data/db.dart';
import '../../../data/repositories/reimbursement_claim_repository.dart';
import '../../../l10n/app_localizations.dart';
import '../../../providers.dart';
import '../../../providers/reimbursement_claim_providers.dart';
import '../../../utils/currencies.dart';
import '../../../utils/format_money.dart';
import '../../../utils/account_type_utils.dart';

/// 打开「登记到账」整页。返回新建记录 id；用户返回则返回 null。
///
/// UI 口径：整页骨架与支出记账页完全同源——RecordingFrame 负责
/// 金额卡/内容卡/详情卡/键盘/操作条的分区与间距，数字键盘直接用
/// RecordingKeypad（运算符竖排右列，底行 再记一笔/= /保存 同款），
/// 详情卡用 RecordingDetailsCard（备注、账户、日期同构）。
Future<int?> openReimbursementClaimEditor(
  BuildContext context, {
  required int ledgerId,
  required List<Transaction> items,
  required double baseTotal,
  required String baseCurrency,
}) {
  return Navigator.of(context).push<int>(
    MaterialPageRoute(
      builder: (_) => ReimbursementClaimEditorPage(
        ledgerId: ledgerId,
        items: items,
        baseTotal: baseTotal,
        baseCurrency: baseCurrency,
      ),
    ),
  );
}

class ReimbursementClaimEditorPage extends ConsumerStatefulWidget {
  const ReimbursementClaimEditorPage({
    super.key,
    required this.ledgerId,
    required this.items,
    required this.baseTotal,
    required this.baseCurrency,
  });

  final int ledgerId;
  final List<Transaction> items;
  final double baseTotal;

  /// 账本本位币。
  final String baseCurrency;

  @override
  ConsumerState<ReimbursementClaimEditorPage> createState() =>
      _ReimbursementClaimEditorPageState();
}

class _ReimbursementClaimEditorPageState
    extends ConsumerState<ReimbursementClaimEditorPage> {
  /// 金额字符串，与记账页一致：由自绘键盘逐位拼。
  late String _amountStr;
  late final TextEditingController _note;
  final FocusNode _noteFocusNode = FocusNode();

  /// 用户手动改过备注后，自动汇总文案不再覆盖它。
  bool _noteEdited = false;
  late DateTime _date = DateTime.now();

  /// 四则运算状态，与记账页一致（左到右即时计算）。
  double _acc = 0;
  String? _op;

  int? _accountId;
  late String _currency;
  bool _accountInitialized = false;

  /// 外币手填汇率（1 到账币种 = ? 本位币）。
  double? _typedRate;

  bool _submitting = false;
  String? _serverError;

  @override
  void initState() {
    super.initState();
    _currency = widget.baseCurrency.toUpperCase();
    _amountStr = widget.baseTotal.toStringAsFixed(2);
    _note = TextEditingController(text: _buildSummaryNote());
    _noteFocusNode.addListener(_onNoteFocusChanged);
  }

  void _onNoteFocusChanged() {
    if (mounted) setState(() {});
  }

  /// 备注默认生成一句汇总，实际报销金额随输入实时更新；手动改过后不再覆盖。
  String _buildSummaryNote() {
    if (widget.items.isEmpty) return '';
    final dates = widget.items.map((t) => t.happenedAt).toList()..sort();
    final first = dates.first;
    final last = dates.last;
    final sameDay = first.year == last.year &&
        first.month == last.month &&
        first.day == last.day;
    final span =
        sameDay ? _fullDate(first) : '从${_fullDate(first)}至${_fullDate(last)}';
    return '$span共${widget.items.length}笔，'
        '可报销金额${_claimableText()}，实际报销${_money(_currentAmount)}';
  }

  String _fullDate(DateTime d) => '${d.year}年${d.month}月${d.day}日';

  /// 可报销金额按各笔原币显示；勾选里混了币种时退回账本本位合计。
  String _claimableText() {
    final codes = widget.items
        .map((t) => (t.currencyCode ?? widget.baseCurrency).toUpperCase())
        .toSet();
    if (codes.length == 1) {
      final sum = widget.items
          .fold<double>(0, (acc, t) => acc + (t.nativeAmount ?? t.amount));
      return _money(sum, codes.first);
    }
    return _money(widget.baseTotal);
  }

  /// 仅在用户没手动编辑过备注时，把自动文案同步成最新金额。
  void _syncAutoNote() {
    if (_noteEdited) return;
    final next = _buildSummaryNote();
    if (_note.text == next) return;
    _note.value = TextEditingValue(
        text: next, selection: TextSelection.collapsed(offset: next.length));
  }

  String _stamp(DateTime d) =>
      '${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  String _label(Transaction t) =>
      (t.note == null || t.note!.trim().isEmpty) ? '支出' : t.note!.trim();

  String _amountOf(Transaction t) =>
      formatMoneyCompact(t.nativeAmount ?? t.amount, trimZeros: false);

  @override
  void dispose() {
    _noteFocusNode.removeListener(_onNoteFocusChanged);
    _noteFocusNode.dispose();
    _note.dispose();
    super.dispose();
  }

  bool get _isForeign => _currency != widget.baseCurrency.toUpperCase();

  Map<String, String> get _rates {
    final raw = ref.watch(effectiveRatesForLedgerProvider).valueOrNull;
    if (raw == null) return const {};
    return {
      for (final e in raw.entries) e.key.toUpperCase(): e.value.rate,
    };
  }

  /// 当前汇率（1 到账币种 = rate 本位币）。同币种恒为 1。
  double? get _rate {
    if (!_isForeign) return 1;
    final typed = _typedRate;
    if (typed != null && typed > 0) return typed;
    final preset = double.tryParse(_rates[_currency] ?? '');
    if (preset != null && preset > 0) return preset;
    return null;
  }

  double get _parsed => double.tryParse(_amountStr) ?? 0;

  /// 当前输入金额（含未确认的运算）。
  double get _currentAmount =>
      _op == null ? _parsed : _compute(_acc, _op!, _parsed).abs();

  double? get _nativeTotal {
    final r = _rate;
    if (r == null) return null;
    return _currentAmount * r;
  }

  bool get _canSubmit {
    final native = _nativeTotal;
    return !_submitting &&
        _op == null &&
        native != null &&
        native > 0.004 &&
        _accountId != null;
  }

  String _money(double value, [String? code]) =>
      '${getCurrencySymbol(code ?? widget.baseCurrency)}${formatMoneyCompact(value, trimZeros: false)}';

  double _compute(double a, String op, double b) {
    final da = Decimal.parse(a.toStringAsFixed(2));
    final db = Decimal.parse(b.toStringAsFixed(2));
    final Decimal r;
    switch (op) {
      case '+':
        r = da + db;
        break;
      case '-':
        r = da - db;
        break;
      case '×':
        r = da * db;
        break;
      case '÷':
        if (db == Decimal.zero) return a; // 除零保护:保持被除数不变
        r = (da.toRational() / db.toRational())
            .toDecimal(scaleOnInfinitePrecision: 12);
        break;
      default:
        return b;
    }
    return double.parse(r.toStringAsFixed(2));
  }

  String _calcResultText() => _compute(_acc, _op!, _parsed)
      .abs()
      .toStringAsFixed(2)
      .replaceFirst(RegExp(r'\.?0+$'), '');

  void _append(String s) {
    setState(() {
      if (s == '.') {
        if (_amountStr.contains('.')) return;
      }
      // 限制两位小数
      if (_amountStr.contains('.')) {
        final dot = _amountStr.indexOf('.');
        final decimals = _amountStr.length - dot - 1;
        if (s != '.' && decimals >= 2) return;
      }
      if (_amountStr == '0' && s != '.') {
        _amountStr = s;
      } else if (_amountStr == '-0' && s != '.') {
        _amountStr = '-$s';
      } else {
        _amountStr += s;
      }
      _serverError = null;
    });
    _syncAutoNote();
    SystemSound.play(SystemSoundType.click);
  }

  void _backspace() {
    setState(() {
      if (_amountStr.isEmpty) return;
      _amountStr = _amountStr.substring(0, _amountStr.length - 1);
      if (_amountStr.isEmpty) _amountStr = '0';
    });
    _syncAutoNote();
    SystemSound.play(SystemSoundType.click);
  }

  void _clearAmount() {
    setState(() {
      _amountStr = '0';
      _acc = 0;
      _op = null;
    });
    _syncAutoNote();
    SystemSound.play(SystemSoundType.click);
  }

  void _applyOp(String op) {
    setState(() {
      final cur = _parsed;
      if (_op == null) {
        _acc = cur;
      } else {
        _acc = _compute(_acc, _op!, cur);
      }
      _op = op;
      _amountStr = '0';
    });
    _syncAutoNote();
    HapticFeedback.selectionClick();
    SystemSound.play(SystemSoundType.click);
  }

  void _applyEquals() {
    if (_op == null) return;
    setState(() {
      final total = _compute(_acc, _op!, _parsed);
      final s = total.abs().toStringAsFixed(2);
      final trimmed = s.contains('.')
          ? s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '')
          : s;
      _amountStr = trimmed.isEmpty ? '0' : trimmed;
      _acc = 0;
      _op = null;
    });
    _syncAutoNote();
    HapticFeedback.selectionClick();
    SystemSound.play(SystemSoundType.click);
  }

  /// 切账户时，把金额重设为"原额合计折成该币种"，与记账页的币种联动一致。
  void _resetAmountForCurrency(double? rate) {
    final double value;
    if (rate == null || rate <= 0) {
      value = widget.baseTotal;
    } else {
      value = widget.baseTotal / rate;
    }
    _amountStr = value.toStringAsFixed(2);
    _acc = 0;
    _op = null;
  }

  void _applyAccount(Account account) {
    setState(() {
      _accountId = account.id;
      _currency = account.currency.toUpperCase();
      _typedRate = null;
      if (_isForeign) {
        _resetAmountForCurrency(double.tryParse(_rates[_currency] ?? ''));
      } else {
        _resetAmountForCurrency(1);
      }
    });
    _syncAutoNote();
  }

  Future<void> _pickAccount(List<Account> accounts) async {
    final l10n = AppLocalizations.of(context);
    final picked = await showDialog<Account>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(l10n.claimAccountPickerTitle),
        children: [
          for (final a in accounts)
            SimpleDialogOption(
              onPressed: () => Navigator.of(ctx).pop(a),
              child: Row(
                children: [
                  Expanded(
                    child: Text(a.name, style: const TextStyle(fontSize: 15)),
                  ),
                  Text(
                    a.currency,
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (a.id == _accountId) ...[
                    const SizedBox(width: 8),
                    Icon(Icons.check,
                        size: 18, color: Theme.of(ctx).colorScheme.primary),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
    if (picked != null) _applyAccount(picked);
  }

  /// 汇率手填：与记账页同一处交互（点折算提示行弹出输入）。
  Future<void> _editRate() async {
    final l10n = AppLocalizations.of(context);
    final controller = TextEditingController(
      text: _typedRate != null ? _typedRate!.toString() : '',
    );
    final value = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.claimRateLabel),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
          ],
          decoration: InputDecoration(
            hintText: '1 $_currency = ? ${widget.baseCurrency}',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(MaterialLocalizations.of(ctx).cancelButtonLabel),
          ),
          FilledButton(
            onPressed: () {
              final v = double.tryParse(controller.text.trim());
              Navigator.of(ctx).pop(v != null && v > 0 ? v : null);
            },
            child: Text(MaterialLocalizations.of(ctx).okButtonLabel),
          ),
        ],
      ),
    );
    controller.dispose();
    if (value != null) setState(() => _typedRate = value);
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(now.year - 5),
      // 到账不可能发生在未来，把上限锁到今天。
      lastDate: now,
    );
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _submit() async {
    if (_submitting) return;
    if (!_canSubmit) return;
    setState(() {
      _submitting = true;
      _serverError = null;
    });
    try {
      final nativeTotal = _nativeTotal!;
      final id = await ref.read(repositoryProvider).createReimbursementClaim(
            ledgerId: widget.ledgerId,
            receivedAt: _date,
            totalReceived: nativeTotal,
            currencyCode: _currency,
            amount: _currentAmount,
            accountId: _accountId,
            transactionIds: [for (final t in widget.items) t.id],
            note: _note.text.trim().isEmpty ? null : _note.text.trim(),
          );
      ref.invalidate(statsRefreshProvider);
      ref.invalidate(reimbursementClaimsProvider(widget.ledgerId));
      if (!mounted) return;
      Navigator.of(context).pop(id);
    } on ReimbursementClaimConflictException {
      if (mounted) {
        setState(() {
          _submitting = false;
          _serverError = AppLocalizations.of(context).claimConflict;
        });
      }
    } on ArgumentError {
      if (mounted) {
        setState(() {
          _submitting = false;
          _serverError = AppLocalizations.of(context).claimInvalidAmount;
        });
      }
    } catch (_) {
      // 兜底:任何未预期异常都要复位按钮,否则会永久停在转圈。
      if (mounted) {
        setState(() {
          _submitting = false;
          _serverError = AppLocalizations.of(context).claimSubmitFailed;
        });
      }
    }
  }

  /// 金额卡下方的折算/差额一行，沿用记账页的提示组件。
  Widget? _conversionHint(AppLocalizations l10n) {
    if (_serverError != null) {
      return RecordingConversionHint(text: _serverError!, error: true);
    }
    if (_isForeign) {
      final native = _nativeTotal;
      if (native == null) {
        return RecordingConversionHint(
          text: l10n.claimNoRateHint,
          error: true,
          onTap: _editRate,
        );
      }
      return RecordingConversionHint(
        text: l10n.claimConvertedTo(_money(native)),
        onTap: _editRate,
      );
    }
    final native = _nativeTotal;
    if (native != null && native > widget.baseTotal + 1e-9) {
      return RecordingConversionHint(
        text: l10n.claimOverReceived(_money(native - widget.baseTotal)),
        onTap: _editRate,
      );
    }
    return null;
  }

  /// 中区内容卡：列出本次到账结清的那几笔（与记账页分类区同为 surface 卡）。
  /// 注意：RecordingFrame 的 category 已包在 SingleChildScrollView 内，
  /// 这里必须是普通 Column，不能再套 ListView（会因高度无界而崩布局）。
  Widget _itemsCard(AppLocalizations l10n, ThemeData theme) {
    final hintColor = theme.colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < widget.items.length; i++) ...[
            if (i > 0)
              Divider(
                height: 14,
                thickness: 1,
                color: BeeCardTheme.of(context).divider.withValues(alpha: .2),
              ),
            _buildItemRow(widget.items[i], hintColor),
          ],
        ],
      ),
    );
  }

  Widget _buildItemRow(Transaction t, Color hintColor) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _label(t),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style:
                    const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
              ),
              const SizedBox(height: 2),
              Text(
                _stamp(t.happenedAt),
                style: TextStyle(fontSize: 11, color: hintColor),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Text(
          '${getCurrencySymbol(widget.baseCurrency)}${_amountOf(t)}',
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final size = MediaQuery.sizeOf(context);
    final compact = size.height - MediaQuery.viewPaddingOf(context).vertical <
        720;
    final narrow = size.width <= 340;
    debugPrint('CLAIM_UI size=$size compact=$compact narrow=$narrow '
        'insets=${MediaQuery.viewInsetsOf(context)} '
        'viewPadding=${MediaQuery.viewPaddingOf(context)}');
    final systemKeyboardVisible =
        MediaQuery.viewInsetsOf(context).bottom > kMinInteractiveDimension;

    // 账户列表到达后补一次默认：优先最近一次登记用过的账户，否则第一个。
    final accounts =
        ref.watch(accountsStreamProvider(widget.ledgerId)).valueOrNull ??
            const <Account>[];
    if (!_accountInitialized && accounts.isNotEmpty) {
      _accountInitialized = true;
      final lastAccountId = ref
          .watch(reimbursementClaimsProvider(widget.ledgerId))
          .valueOrNull
          ?.firstOrNull
          ?.accountId;
      final target = accounts.firstWhere(
        (a) => a.id == lastAccountId,
        orElse: () => accounts.first,
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _applyAccount(target);
      });
    }

    final account = accounts.where((a) => a.id == _accountId).firstOrNull;

    final headerHeight =
        size.height - MediaQuery.viewPaddingOf(context).vertical < 720
            ? (size.width <= 340 ? 44.0 : 46.0)
            : 50.0;
    final gap = compact && narrow ? 6.0 : 8.0;
    final cards = BeeCardTheme.of(context);
    final amountCard = RecordingAmountCard(
      compact: compact,
      currency: RecordingCurrencyControl(
        currency: _currency,
        onTap: accounts.isEmpty ? null : () => _pickAccount(accounts),
      ),
      symbol: _currency == 'USD' ? 'US\$' : getCurrencySymbol(_currency),
      ledger: Text(
        l10n.claimSheetSummary(widget.items.length, _money(widget.baseTotal)),
        style: TextStyle(fontSize: 12, color: theme.colorScheme.onSurfaceVariant),
      ),
      amount: _amountStr,
      hint: _op == null
          ? l10n.v4RecordingCalculationHint
          : '= ${_calcResultText()}',
      conversion: _conversionHint(l10n),
    );
    final detailsCard = BeeSurface(
      key: const ValueKey('recording-details'),
      borderRadius: BorderRadius.circular(18),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        SizedBox(
          height: 62,
          child: Row(children: [
            Expanded(
              child: RecordingNoteField(
                focusNode: _noteFocusNode,
                controller: _note,
                hint: l10n.commonNoteHint,
                maxLines: 2,
                onChanged: (_) {
                  _noteEdited = true;
                  setState(() {});
                },
              ),
            ),
          ]),
        ),
        Divider(
            height: 1,
            thickness: .6,
            color: theme.dividerColor.withValues(alpha: .2)),
        SizedBox(
          height: 44,
          child: Row(children: [
            Expanded(
              child: RecordingAccountControl(
                label: account?.name ?? l10n.claimAccountEmpty,
                onTap: () => _pickAccount(accounts),
                fontSize: narrow ? 11 : 12,
                icon: account == null
                    ? null
                    : AccountTypeIcon(type: account.type, size: 18),
              ),
            ),
            const SizedBox(width: 4),
            Flexible(
              child: RecordingAccountControl(
                label: DateFormat.MMMd(l10n.localeName).format(_date),
                onTap: _pickDate,
                fontSize: narrow ? 11 : 12,
                icon: const BeeLineIcon('Calendar', size: 18),
              ),
            ),
          ]),
        ),
      ]),
    );
    return Scaffold(
      backgroundColor: cards.canvas,
      body: Column(children: [
        SizedBox(height: MediaQuery.paddingOf(context).top),
        _buildHeader(context, l10n, headerHeight),
        SizedBox(height: gap),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: amountCard,
        ),
        SizedBox(height: gap),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(22),
              child: ColoredBox(
                color: cards.surface,
                child: SingleChildScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  child: _itemsCard(l10n, theme),
                ),
              ),
            ),
          ),
        ),
        SizedBox(height: gap),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: detailsCard,
        ),
        Material(
          color: cards.canvas,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!systemKeyboardVisible)
                  RecordingKeypad(
                    compact: compact,
                    onDigit: _append,
                    onOperator: _applyOp,
                    onBackspace: _backspace,
                    onClear: _clearAmount,
                    deleteLabel: l10n.commonDelete,
                  ),
                SizedBox(height: compact && narrow ? 5 : 7),
                RecordingActions(
                  showSaveNext: false,
                  saveLabel: l10n.claimSubmit,
                  onEquals: _applyEquals,
                  saving: _submitting,
                  onSave: _canSubmit ? _submit : null,
                ),
              ],
            ),
          ),
        ),
      ]),
    );
  }
  }

  /// 顶栏与记账页 RecordingHeader 同构：左 ChevronLeft 返回、居中标题、
  /// 高度 46/50 随屏幕高度变化，标题字号取 bodyMedium 13。
  Widget _buildHeader(
      BuildContext context, AppLocalizations l10n, double height) {
    final titleStyle = Theme.of(context)
        .textTheme
        .bodyMedium!
        .copyWith(fontSize: 13, fontWeight: FontWeight.w600);
    return SizedBox(
      height: height,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          BeeIconButton(
            label: l10n.commonBack,
            icon: const BeeLineIcon('ChevronLeft', size: 22),
            onPressed: () => Navigator.maybePop(context),
          ),
          Expanded(
            child: Align(
              alignment: Alignment.bottomCenter,
              heightFactor: 1,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 240),
                child: Text(
                  l10n.claimSheetTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: titleStyle,
                ),
              ),
            ),
          ),
          const SizedBox(width: 48),
        ]),
      ),
    );
  }
