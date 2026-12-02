import 'package:beecount_ui/beecount_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../data/repositories/reimbursement_claim_repository.dart';
import '../../../l10n/app_localizations.dart';
import '../../../providers.dart';
import '../../../providers/reimbursement_claim_providers.dart';
import '../../../utils/currencies.dart';
import '../../../utils/format_money.dart';

/// 报销记录详情：到账总额、未报部分、每笔分摊，以及整批撤销入口。
class ReimbursementClaimDetailPage extends ConsumerWidget {
  const ReimbursementClaimDetailPage({super.key, required this.claimId});

  final int claimId;

  String _money(String currency, double value) =>
      '${getCurrencySymbol(currency)}${formatMoneyCompact(value, trimZeros: false)}';

  Future<void> _revoke(
    BuildContext context,
    WidgetRef ref,
    ReimbursementClaimSummary summary,
    String currency,
  ) async {
    final l10n = AppLocalizations.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.claimRevokeTitle),
        content: Text(l10n.claimRevokeConfirm(
          summary.itemCount,
          _money(currency, summary.baseTotal),
        )),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l10n.claimCancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(
              l10n.claimRevokeAction,
              style:
                  TextStyle(color: Theme.of(dialogContext).colorScheme.error),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    final ledgerId = ref.read(currentLedgerIdProvider);
    await ref.read(repositoryProvider).revokeReimbursementClaim(claimId);
    ref.invalidate(statsRefreshProvider);
    ref.invalidate(pendingReimbursementsProvider(ledgerId));
    ref.invalidate(reimbursementClaimsProvider(ledgerId));
    if (context.mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final currency =
        ref.watch(currentLedgerProvider).valueOrNull?.currency ?? 'CNY';
    final summaryAsync = ref.watch(reimbursementClaimSummaryProvider(claimId));
    final linesAsync = ref.watch(reimbursementClaimLinesProvider(claimId));
    final hintColor = Theme.of(context).colorScheme.onSurfaceVariant;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.claimsPageTitle),
        centerTitle: false,
      ),
      body: summaryAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('$e')),
        data: (summary) {
          // 记录刚被撤销(或不存在):显示空态而不是崩溃。
          if (summary == null) {
            return Center(
              child: Text(l10n.claimsEmptyTitle,
                  style: TextStyle(fontSize: 14, color: hintColor)),
            );
          }
          final date =
              DateFormat.yMMMd(l10n.localeName).format(summary.receivedAt);
          return ListView(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
            children: [
              BeeSurface(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l10n.claimAmountLabel,
                        style: TextStyle(fontSize: 13, color: hintColor)),
                    const SizedBox(height: 6),
                    Text(
                      _money(summary.currencyCode, summary.amount),
                      style: const TextStyle(
                        fontSize: 34,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.5,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      [
                        date,
                        if (summary.accountName != null) summary.accountName!,
                        l10n.pendingMonthCount(summary.itemCount),
                        l10n.claimBaseTotalLabel(
                            _money(currency, summary.baseTotal)),
                      ].join(' · '),
                      style: TextStyle(fontSize: 12, color: hintColor),
                    ),
                    if (summary.currencyCode.toUpperCase() !=
                        currency.toUpperCase()) ...[
                      const SizedBox(height: 4),
                      Text(
                        '≈ ${_money(currency, summary.totalReceived)}',
                        style: TextStyle(fontSize: 12, color: hintColor),
                      ),
                    ],
                    if (summary.overReceivedAmount > 0.004) ...[
                      const SizedBox(height: 4),
                      Text(
                        l10n.claimOverReceived(
                            _money(currency, summary.overReceivedAmount)),
                        style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(context).colorScheme.tertiary,
                        ),
                      ),
                    ],
                    if (summary.unreportedAmount > 0.004) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: Theme.of(context)
                              .colorScheme
                              .primary
                              .withValues(alpha: .12),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                l10n.claimDetailUnreportedLabel,
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                            Text(
                              _money(currency, summary.unreportedAmount),
                              style: const TextStyle(
                                  fontSize: 13, fontWeight: FontWeight.w700),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
              linesAsync.when(
                loading: () => const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Center(child: CircularProgressIndicator()),
                ),
                error: (e, _) => Text('$e'),
                data: (lines) => BeeSurface(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < lines.length; i++) ...[
                        if (i > 0)
                          Divider(
                            height: 0.6,
                            thickness: 0.6,
                            indent: 16,
                            endIndent: 16,
                            color: BeeCardTheme.of(context)
                                .divider
                                .withValues(alpha: .2),
                          ),
                        _line(context, l10n, lines[i], currency, hintColor),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Center(
                child: TextButton(
                  onPressed: () => _revoke(context, ref, summary, currency),
                  child: Text(
                    l10n.claimRevoke,
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                        fontWeight: FontWeight.w500),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _line(
    BuildContext context,
    AppLocalizations l10n,
    ReimbursementClaimLine line,
    String currency,
    Color hintColor,
  ) {
    final title = line.categoryName?.trim().isNotEmpty == true
        ? line.categoryName!
        : (line.note?.trim().isNotEmpty == true ? line.note! : '');
    final date = DateFormat.MMMd(l10n.localeName).format(line.happenedAt);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title.isEmpty ? date : title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w500),
                ),
                const SizedBox(height: 3),
                Text(
                  l10n.claimDetailItemMeta(
                    _money(currency, line.baseAmount),
                    _money(currency, line.received),
                  ),
                  style: TextStyle(fontSize: 12, color: hintColor),
                ),
              ],
            ),
          ),
          Text(
            date,
            style: TextStyle(fontSize: 12, color: hintColor),
          ),
        ],
      ),
    );
  }
}
