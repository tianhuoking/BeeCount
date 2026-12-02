import '../data/db.dart';

/// 「垫付待报销」清单页的聚合计算。
///
/// 全部是纯函数：输入交易列表，输出页面需要的数字与分组。
/// 放到这里而不是页面里，是为了能脱离 Widget 直接单测——
/// 笔数、最早天数、按月分组这三件事最容易算错，也最不容易在界面上看出来。
///
/// 金额口径固定为 `nativeAmount ?? amount`，与 `personalExpenseAmount`
/// 及统计 SQL 的 `COALESCE(native_amount, amount)` 完全一致。
class PendingSummary {
  const PendingSummary({
    required this.count,
    required this.total,
    this.earliest,
  });

  const PendingSummary.empty()
      : count = 0,
        total = 0,
        earliest = null;

  /// 笔数。
  final int count;

  /// 合计金额（账本本位币口径）。
  final double total;

  /// 最早一笔的发生时间；空列表为 null。
  final DateTime? earliest;

  /// 最早一笔距今多少个自然日（不足一天按 0 算）。
  ///
  /// 用自然日而不是 24 小时累加：用户说"垫了 3 天"指的是日历日。
  int oldestDays(DateTime now) {
    final from = earliest;
    if (from == null) return 0;
    final a = DateTime(now.year, now.month, now.day);
    final b = DateTime(from.year, from.month, from.day);
    final days = a.difference(b).inDays;
    return days < 0 ? 0 : days;
  }
}

/// 该笔交易计入"垫付待报销"的金额。
double _pendingAmountOf(Transaction t) => t.nativeAmount ?? t.amount;

/// 汇总笔数、合计与最早发生时间。
PendingSummary summarizePending(List<Transaction> items) {
  if (items.isEmpty) return const PendingSummary.empty();
  var total = 0.0;
  var earliest = items.first.happenedAt;
  for (final t in items) {
    total += _pendingAmountOf(t);
    if (t.happenedAt.isBefore(earliest)) earliest = t.happenedAt;
  }
  return PendingSummary(
    count: items.length,
    total: total,
    earliest: earliest,
  );
}

/// 按自然月分组，key 为该月 1 日，倒序（最近的月份在前）。
///
/// 只包含真正有数据的月份——月份选择器据此渲染，避免出现点进去是空的月份。
List<({DateTime month, int count})> pendingMonthBuckets(
  List<Transaction> items,
) {
  final counter = <DateTime, int>{};
  for (final t in items) {
    final key = DateTime(t.happenedAt.year, t.happenedAt.month, 1);
    counter[key] = (counter[key] ?? 0) + 1;
  }
  final keys = counter.keys.toList()..sort((a, b) => b.compareTo(a));
  return [for (final k in keys) (month: k, count: counter[k]!)];
}

/// 按月份筛选；[month] 为 null 表示"全部月份"。
///
/// 传入的 [month] 只需年月正确，内部会归一到该月 1 日再比较。
List<Transaction> filterPendingByMonth(
  List<Transaction> items,
  DateTime? month,
) {
  if (month == null) return items;
  return [
    for (final t in items)
      if (t.happenedAt.year == month.year && t.happenedAt.month == month.month)
        t,
  ];
}
