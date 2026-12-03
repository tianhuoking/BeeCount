import 'package:beecount_ui/beecount_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/db.dart';
import '../../l10n/app_localizations.dart';
import '../../providers.dart';
import '../../providers/member_providers.dart';
import '../../styles/tokens.dart';
import '../../utils/format_money.dart';
import '../shared/scaffold/widgets/page_scaffold.dart';
import 'member_display.dart';

/// 成员账单：按承担人拆分区间内的支出。
///
/// 只读页面。金额折算规则与首页合计完全一致（报销中记 0、已报销记实付
/// 差额），因此各行之和恒等于同区间首页支出，见
/// `LocalStatisticsRepository.expenseByMemberInRange`。
class MemberBillPage extends ConsumerStatefulWidget {
  const MemberBillPage({super.key});

  @override
  ConsumerState<MemberBillPage> createState() => _MemberBillPageState();
}

class _MemberBillPageState extends ConsumerState<MemberBillPage> {
  /// month / year / all，与成员账单入口所在洞察页的档位语义一致。
  String _scope = 'month';

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final ledgerId = ref.watch(currentLedgerIdProvider);
    final async = ref.watch(
        memberBillProvider((ledgerId: ledgerId, scope: _scope)));
    return V4PageScaffold(
      body: Column(children: [
        BeePageHeader(
          title: l.memberBillTitle,
          leading: const BackButton(),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(15, 2, 15, 8),
          child: BeeCompactTabs<String>(
            value: _scope,
            items: [
              BeeSegment('month', l.memberBillPeriodMonth),
              BeeSegment('year', l.memberBillPeriodYear),
              BeeSegment('all', l.memberBillPeriodAll),
            ],
            onChanged: (value) => setState(() => _scope = value),
          ),
        ),
        Expanded(
          child: async.when(
            skipLoadingOnReload: true,
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (_, __) => Center(
              child: BeeStatus(
                label: l.commonError,
                tone: BeeTone.error,
                action: BeeButton(
                  label: l.v4RecordingRetry,
                  onPressed: () => ref.invalidate(memberBillProvider(
                      (ledgerId: ledgerId, scope: _scope))),
                ),
              ),
            ),
            data: (result) => _buildBody(l, result),
          ),
        ),
      ]),
    );
  }

  Widget _buildBody(AppLocalizations l, MemberBillResult result) {
    final currency = ref.watch(currentLedgerCurrencyProvider);
    final hidden = ref.watch(hideAmountsProvider);
    final muted = BeeTokens.textSecondary(context);
    final periodLabel = switch (_scope) {
      'year' => l.memberBillPeriodYear,
      'all' => l.memberBillPeriodAll,
      _ => l.memberBillPeriodMonth,
    };
    String money(double value) => hidden
        ? '****'
        : formatDisplayAmount(value,
            currencyCode: currency, showCurrency: true, signed: false);

    final rows = _resolveRows(result);
    final total = result.total;

    if (rows.isEmpty || total <= 0) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(40, 0, 40, 90),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.donut_large_outlined,
                size: 42, color: muted.withValues(alpha: .45)),
            const SizedBox(height: 14),
            Text(l.memberBillEmptyTitle,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
            const SizedBox(height: 8),
            Text(
              l.memberBillEmptyHint,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, height: 1.7, color: muted),
            ),
          ]),
        ),
      );
    }

    final bottom = MediaQuery.paddingOf(context).bottom;
    return ListView(
      padding: EdgeInsets.fromLTRB(12, 2, 12, bottom + 20),
      children: [
        _summaryCard(l, periodLabel, total, rows, money, muted),
        const SizedBox(height: 12),
        _memberCard(rows, total, money, muted),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Text(
            l.memberBillSubtitle,
            style: TextStyle(fontSize: 11, height: 1.6, color: muted),
          ),
        ),
      ],
    );
  }

  /// 把「没有指定承担人」的历史交易并入「本人」，再按成员名单顺序展开。
  ///
  /// 名单顺序而不是金额顺序：成员位置固定，切档位时眼睛不用重新找。
  /// 停用成员只在有支出时出现，避免死名单占屏。
  List<_BillRow> _resolveRows(MemberBillResult result) {
    final members = ref.watch(allMembersProvider).valueOrNull ?? const <Member>[];
    final selfId = ref.watch(selfMemberIdProvider);

    final byMember = <int?, ({double expense, int count})>{};
    for (final row in result.rows) {
      // NULL = 未指定承担人，按「本人」统计。
      final key = row.memberId ?? selfId;
      final prev = byMember[key];
      byMember[key] = (
        expense: (prev?.expense ?? 0) + row.expense,
        count: (prev?.count ?? 0) + row.count,
      );
    }

    final out = <_BillRow>[];
    final consumed = <int?>{};
    for (final member in members) {
      final hit = byMember[member.id];
      if (!member.isActive && hit == null) continue;
      consumed.add(member.id);
      if (member.isSelf) {
        // 本人行要带上「未指定」那一份。
        consumed.add(null);
        final orphan = byMember[null];
        final merged = (
          expense: (hit?.expense ?? 0) + (orphan?.expense ?? 0),
          count: (hit?.count ?? 0) + (orphan?.count ?? 0),
        );
        out.add(_BillRow(member: member, expense: merged.expense, count: merged.count));
      } else {
        out.add(_BillRow(
            member: member, expense: hit?.expense ?? 0, count: hit?.count ?? 0));
      }
    }
    // 名单里已经没有的成员 id（成员被删但交易仍挂着）也给出兜底行。
    for (final entry in byMember.entries) {
      if (consumed.contains(entry.key) || entry.key == null) continue;
      out.add(_BillRow(
          member: null, expense: entry.value.expense, count: entry.value.count));
    }
    // 「本人」缺失时，未指定那一份单独成行。
    final orphan = byMember[null];
    if (orphan != null && !consumed.contains(null)) {
      out.insert(0, _BillRow(member: null, expense: orphan.expense, count: orphan.count));
    }
    return out;
  }

  Widget _summaryCard(AppLocalizations l, String periodLabel, double total,
      List<_BillRow> rows, String Function(double) money, Color muted) {
    final spenders = rows.where((r) => r.expense > 0).length;
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 15, 18, 15),
      decoration: BoxDecoration(
        color: BeeTokens.surface(context),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('$periodLabel · ${l.memberBillTotalLabel}',
            style: TextStyle(fontSize: 12, color: muted)),
        const SizedBox(height: 6),
        Text(
          money(total),
          style: const TextStyle(
              fontSize: 28, fontWeight: FontWeight.w600, letterSpacing: -.4),
        ),
        const SizedBox(height: 4),
        Text(
          l.memberBillSpenderSummary(spenders),
          style: TextStyle(fontSize: 12, color: muted),
        ),
      ]),
    );
  }

  Widget _memberCard(List<_BillRow> rows, double total,
      String Function(double) money, Color muted) {
    final maxExpense = rows.fold<double>(0, (m, r) => r.expense > m ? r.expense : m);
    return Container(
      decoration: BoxDecoration(
        color: BeeTokens.surface(context),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(children: [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0)
            Divider(
                height: .6,
                thickness: .6,
                indent: 14,
                endIndent: 14,
                color: Theme.of(context).dividerColor.withValues(alpha: .35)),
          _memberRow(rows[i], total, maxExpense, money, muted),
        ],
      ]),
    );
  }

  Widget _memberRow(_BillRow row, double total, double maxExpense,
      String Function(double) money, Color muted) {
    final l = AppLocalizations.of(context);
    final member = row.member;
    final dotColor = member == null
        ? muted
        : memberDotColor(member, fallback: Theme.of(context).colorScheme.primary);
    final active = member?.isActive ?? true;
    final ratio = total <= 0 ? 0.0 : row.expense / total;
    final barRatio = maxExpense <= 0 ? 0.0 : row.expense / maxExpense;
    final zero = row.expense <= 0;

    final tags = <Widget>[
      if (member?.isSelf ?? false) _tag(l.memberSelf, muted: false),
      if (isPublicMember(member)) _tag(l.memberPublicTag, muted: true),
      if (!active) _tag(l.memberInactiveTag, muted: true),
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 11, 16, 11),
      child: Row(children: [
        Opacity(
          opacity: active ? 1 : .35,
          child: Container(
            width: 26,
            height: 26,
            decoration:
                BoxDecoration(color: dotColor, shape: BoxShape.circle),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Flexible(
                child: Text(
                  member?.name ?? l.memberSelf,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: active ? null : muted,
                  ),
                ),
              ),
              for (final tag in tags) ...[const SizedBox(width: 6), tag],
            ]),
            const SizedBox(height: 7),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: Container(
                height: 4,
                color: BeeTokens.surfaceSecondary(context),
                child: FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: barRatio.clamp(0.0, 1.0),
                  child: Container(color: dotColor),
                ),
              ),
            ),
          ]),
        ),
        const SizedBox(width: 12),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(
            money(row.expense),
            style: TextStyle(
              fontSize: 15,
              fontWeight: zero ? FontWeight.w500 : FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: zero ? muted.withValues(alpha: .7) : null,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            zero
                ? l.memberTransactionCount(0)
                : '${(ratio * 100).round()}% · ${l.memberTransactionCount(row.count)}',
            style: TextStyle(
              fontSize: 11,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: muted,
            ),
          ),
        ]),
      ]),
    );
  }

  Widget _tag(String label, {required bool muted}) {
    final primary = Theme.of(context).colorScheme.primary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: muted
            ? BeeTokens.surfaceSecondary(context)
            : primary.withValues(alpha: .18),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: muted ? BeeTokens.textSecondary(context) : primary,
        ),
      ),
    );
  }
}

/// 成员账单里的一行：成员可能已从名单中删除（[member] 为 null）。
class _BillRow {
  const _BillRow(
      {required this.member, required this.expense, required this.count});

  final Member? member;
  final double expense;
  final int count;
}
