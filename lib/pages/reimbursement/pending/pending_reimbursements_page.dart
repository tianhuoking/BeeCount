import 'package:beecount_ui/beecount_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../data/db.dart';
import '../../../l10n/app_localizations.dart';
import '../../../providers.dart';
import '../../../utils/currencies.dart';
import '../../../utils/format_money.dart';
import '../../../utils/reimbursement_pending_group.dart';
import '../../../utils/transaction_edit_utils.dart';
import '../../../providers/reimbursement_claim_providers.dart';
import '../../shared/transactions/transaction_list_item.dart';
import '../claim/claim_editor_page.dart';
import '../claim/reimbursement_claims_page.dart';

/// 垫付待报销清单页。
///
/// 口径：全部「报销中」的支出（不限月份），默认展示全部，可用月份胶囊筛选。
/// 首页那行是"本月"口径，本页默认是"全部"口径，两者数字不同属预期——
/// 汇总卡副文本给出笔数与最早垫付天数来消解困惑。
///
/// 本版只读：勾选框仅用于计数，「生成报销单」恒禁用，等待单据体系（R2）。
class PendingReimbursementsPage extends ConsumerStatefulWidget {
  const PendingReimbursementsPage({super.key});

  @override
  ConsumerState<PendingReimbursementsPage> createState() =>
      _PendingReimbursementsPageState();
}

class _PendingReimbursementsPageState
    extends ConsumerState<PendingReimbursementsPage> {
  /// null = 全部月份。
  DateTime? _month;
  final Set<int> _selected = {};

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final ledgerId = ref.watch(currentLedgerIdProvider);
    final async = ref.watch(pendingReimbursementsProvider(ledgerId));
    final categories = ref.watch(categoriesProvider).valueOrNull ?? const [];
    final accounts =
        ref.watch(allAccountsStreamProvider).valueOrNull ?? const [];
    final currency =
        ref.watch(currentLedgerProvider).valueOrNull?.currency ?? 'CNY';
    final claimsCount =
        ref.watch(reimbursementClaimsProvider(ledgerId)).valueOrNull?.length ??
            0;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.reimbursementAdvancePending),
        centerTitle: false,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(
                  builder: (_) => const ReimbursementClaimsPage()),
            ),
            child: Text(
              claimsCount == 0
                  ? l10n.claimsPageTitle
                  : l10n.claimsEntry(claimsCount),
              style: const TextStyle(fontSize: 13),
            ),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('$e')),
        data: (all) {
          if (all.isEmpty) {
            return _empty(l10n);
          }
          final filtered = filterPendingByMonth(all, _month);
          final summary = summarizePending(filtered);
          return Column(
            children: [
              _summaryCard(l10n, summary, all, currency),
              Expanded(
                child: filtered.isEmpty
                    ? _empty(l10n)
                    : _listCard(filtered, categories, accounts, l10n),
              ),
              _bottomBar(l10n, all, currency, ledgerId),
            ],
          );
        },
      ),
    );
  }

  /// 汇总卡：合计 + 笔数/最早垫付天数 + 月份胶囊。
  Widget _summaryCard(
    AppLocalizations l10n,
    PendingSummary summary,
    List<Transaction> all,
    String currency,
  ) {
    final now = DateTime.now();
    final buckets = pendingMonthBuckets(all);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: BeeSurface(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.pendingTotal,
                        style: TextStyle(
                          fontSize: 13,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '${getCurrencySymbol(currency)}'
                        '${formatMoneyCompact(summary.total, trimZeros: false)}',
                        style: const TextStyle(
                          fontSize: 34,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.5,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        l10n.pendingSummaryTemplate(
                            summary.count, summary.oldestDays(now)),
                        style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                _monthPill(l10n, buckets),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// 月份胶囊：未筛选显示「全部月份」。
  Widget _monthPill(
    AppLocalizations l10n,
    List<({DateTime month, int count})> buckets,
  ) {
    final label = _month == null
        ? l10n.pendingMonthAll
        : MaterialLocalizations.of(context)
            .formatMonthYear(DateTime(_month!.year, _month!.month));
    final active = _month != null;
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: () => _pickMonth(l10n, buckets),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: active
              ? Theme.of(context).colorScheme.primary.withValues(alpha: .16)
              : BeeCardTheme.of(context).soft,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: active ? FontWeight.w600 : FontWeight.w400,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          Icon(Icons.expand_more,
              size: 14, color: Theme.of(context).colorScheme.onSurfaceVariant),
        ]),
      ),
    );
  }

  /// 列表卡：复用明细同款行，行首加勾选框（不改整行点击行为）。
  Widget _listCard(
    List<Transaction> items,
    List<Category> categories,
    List<Account> accounts,
    AppLocalizations l10n,
  ) {
    final byId = {for (final c in categories) c.id: c};
    final accountById = {for (final a in accounts) a.id: a.name};
    final divider = Divider(
      height: 0.6,
      thickness: 0.6,
      indent: 16,
      endIndent: 16,
      color: BeeCardTheme.of(context).divider.withValues(alpha: .2),
    );
    // 卡片按内容高度收敛（一两笔时不撑满整屏），超出再整体滚动。
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      child: BeeSurface(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) divider,
              _row(items[i], byId, accountById, l10n),
            ],
          ],
        ),
      ),
    );
  }

  Widget _row(
    Transaction t,
    Map<int, Category> byId,
    Map<int, String> accountById,
    AppLocalizations l10n,
  ) {
    final category = t.categoryId == null ? null : byId[t.categoryId];
    final accountName = t.accountId == null ? null : accountById[t.accountId];
    // 跨月混排，行内必须能看出哪天：借用账户槽显示「月日 · 账户」。
    final meta = [
      DateFormat.MMMd(l10n.localeName).format(t.happenedAt),
      if (accountName != null) accountName,
    ].join(' · ');
    return TransactionListItem(
      icon: Icons.receipt_long_outlined,
      category: category,
      title: t.note ?? '',
      categoryName: category?.name,
      amount: t.amount,
      nativeAmount: t.nativeAmount,
      currencyCode: t.currencyCode,
      isExpense: true,
      happenedAt: t.happenedAt,
      accountName: meta,
      horizontalInset: 4,
      leading: _checkbox(
        checked: _selected.contains(t.id),
        onTap: () => setState(() {
          if (!_selected.remove(t.id)) _selected.add(t.id);
        }),
      ),
      onTap: () => TransactionEditUtils.editTransaction(
        context,
        ref,
        t,
        category,
      ),
    );
  }

  /// 勾选框：自己消化点击，避免触发整行 onTap。
  Widget _checkbox({required bool checked, required VoidCallback onTap}) {
    final primary = Theme.of(context).colorScheme.primary;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.only(right: 6, top: 4, bottom: 4),
        child: Container(
          width: 20,
          height: 20,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: checked ? primary : const Color(0xFFC7C7CC),
              width: 1.5,
            ),
            color: checked ? primary : Colors.transparent,
          ),
          child: checked
              ? Icon(Icons.check,
                  size: 14, color: Theme.of(context).colorScheme.onPrimary)
              : null,
        ),
      ),
    );
  }

  Widget _empty(AppLocalizations l10n) {
    final hint = Theme.of(context).colorScheme.onSurfaceVariant;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: BeeCardTheme.of(context).soft,
              borderRadius: BorderRadius.circular(18),
            ),
            child: const Center(
                child: Icon(Icons.receipt_long_outlined, size: 24)),
          ),
          const SizedBox(height: 10),
          Text(l10n.pendingEmptyTitle,
              style:
                  const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 48),
            child: Text(
              l10n.pendingEmptyHint,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: hint, height: 1.6),
            ),
          ),
        ],
      ),
    );
  }

  /// 底部条：已选计数 + 「登记到账」。未勾选时禁用。
  Widget _bottomBar(
    AppLocalizations l10n,
    List<Transaction> all,
    String currency,
    int ledgerId,
  ) {
    final canSubmit = _selected.isNotEmpty;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
        child: Row(
          children: [
            Expanded(
              child: Text(
                l10n.pendingSelectedCount(_selected.length),
                style: TextStyle(
                  fontSize: 13,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            FilledButton(
              onPressed: canSubmit
                  ? () => _openClaimSheet(l10n, all, currency, ledgerId)
                  : null,
              child: Text(l10n.pendingGenerateClaim),
            ),
          ],
        ),
      ),
    );
  }

  /// 勾选 → 登记到账。成功后清空勾选并刷新三处计数。
  Future<void> _openClaimSheet(
    AppLocalizations l10n,
    List<Transaction> all,
    String currency,
    int ledgerId,
  ) async {
    final items = [
      for (final t in all)
        if (_selected.contains(t.id)) t,
    ];
    if (items.isEmpty) return;
    final baseTotal = items.fold<double>(
      0,
      (sum, t) => sum + (t.nativeAmount ?? t.amount),
    );

    final claimId = await openReimbursementClaimEditor(
      context,
      ledgerId: ledgerId,
      items: items,
      baseTotal: baseTotal,
      baseCurrency: currency,
    );
    if (claimId == null || !mounted) return;

    setState(_selected.clear);
    ref.invalidate(statsRefreshProvider);
    ref.invalidate(pendingReimbursementsProvider(ledgerId));
    ref.invalidate(reimbursementClaimsProvider(ledgerId));

    final money =
        '${getCurrencySymbol(currency)}${formatMoneyCompact(baseTotal, trimZeros: false)}';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(l10n.claimDone(items.length, money))),
    );
  }

  /// 月份弹层：只列有数据的月份，每条带笔数。
  Future<void> _pickMonth(
    AppLocalizations l10n,
    List<({DateTime month, int count})> buckets,
  ) async {
    await showBeeSheet<void>(
      context,
      title: l10n.pendingMonthPickerTitle,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            title: Text(l10n.pendingMonthAll),
            trailing: _month == null
                ? Icon(Icons.check,
                    color: Theme.of(context).colorScheme.primary)
                : null,
            onTap: () {
              setState(() => _month = null);
              Navigator.of(context).pop();
            },
          ),
          for (final b in buckets)
            ListTile(
              title: Text(MaterialLocalizations.of(context)
                  .formatMonthYear(DateTime(b.month.year, b.month.month))),
              trailing: Text(
                l10n.pendingMonthCount(b.count),
                style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
              onTap: () {
                setState(() => _month = b.month);
                Navigator.of(context).pop();
              },
            ),
        ],
      ),
    );
  }
}
