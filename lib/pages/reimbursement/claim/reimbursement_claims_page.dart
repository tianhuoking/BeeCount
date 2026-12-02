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
import 'claim_detail_page.dart';

/// 报销记录列表。按到账日期倒序，点进详情可撤销。
class ReimbursementClaimsPage extends ConsumerWidget {
  const ReimbursementClaimsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final ledgerId = ref.watch(currentLedgerIdProvider);
    final currency =
        ref.watch(currentLedgerProvider).valueOrNull?.currency ?? 'CNY';
    final async = ref.watch(reimbursementClaimsProvider(ledgerId));

    return Scaffold(
      appBar: AppBar(title: Text(l10n.claimsPageTitle), centerTitle: false),
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('$e')),
        data: (claims) {
          if (claims.isEmpty) return _empty(context, l10n);
          return ListView(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
            children: [
              BeeSurface(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < claims.length; i++) ...[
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
                      _row(context, l10n, claims[i], currency),
                    ],
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _row(
    BuildContext context,
    AppLocalizations l10n,
    ReimbursementClaimSummary claim,
    String currency,
  ) {
    final hintColor = Theme.of(context).colorScheme.onSurfaceVariant;
    final note = claim.note?.trim();
    final date = DateFormat.yMMMd(l10n.localeName).format(claim.receivedAt);
    // 主金额按到账币种展示（账户真实入账额），副行补账户与本位币折算。
    final money = '${getCurrencySymbol(claim.currencyCode)}'
        '${formatMoneyCompact(claim.amount, trimZeros: false)}';
    final isForeign =
        claim.currencyCode.toUpperCase() != currency.toUpperCase();
    final metaParts = [
      date,
      if (claim.accountName != null) claim.accountName!,
      if (isForeign)
        '≈ ${getCurrencySymbol(currency)}${formatMoneyCompact(claim.totalReceived, trimZeros: false)}',
    ];
    return InkWell(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ReimbursementClaimDetailPage(claimId: claim.id),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(money,
                          style: const TextStyle(
                              fontSize: 17, fontWeight: FontWeight.w700)),
                      const SizedBox(width: 8),
                      Text(
                        l10n.pendingMonthCount(claim.itemCount),
                        style: TextStyle(fontSize: 12, color: hintColor),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    note == null || note.isEmpty
                        ? metaParts.join(' · ')
                        : '${metaParts.join(' · ')} · ${note.split('\n').first}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: hintColor),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right, size: 18, color: hintColor),
          ],
        ),
      ),
    );
  }

  Widget _empty(BuildContext context, AppLocalizations l10n) {
    final hintColor = Theme.of(context).colorScheme.onSurfaceVariant;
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
          Text(l10n.claimsEmptyTitle,
              style:
                  const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 48),
            child: Text(
              l10n.claimsEmptyHint,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: hintColor, height: 1.6),
            ),
          ),
        ],
      ),
    );
  }
}
