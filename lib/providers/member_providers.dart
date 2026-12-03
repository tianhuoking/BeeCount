import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/db.dart';
import '../utils/month_range.dart';
import 'database_providers.dart';
import 'statistics_providers.dart';

/// 全部成员（含已停用），按 `sortOrder` 排序。
///
/// 成员是**全局名单**，不按账本隔离；切换账本不重建。
/// 与共享账本的协作成员（`LedgerMembers`）无关，不要混用。
final allMembersProvider = StreamProvider<List<Member>>((ref) {
  final repo = ref.watch(repositoryProvider);
  return repo.watchAllMembers();
});

/// 启用中的成员：记账页选择器用（停用成员不出现在选择列表）。
final activeMembersProvider = Provider<List<Member>>((ref) {
  final all = ref.watch(allMembersProvider).valueOrNull ?? const <Member>[];
  return all.where((m) => m.isActive).toList(growable: false);
});

/// 「本人」成员。库内缺失时返回 null —— 统计口径把 `member_id` 为 NULL 的交易
/// 也视为本人，所以缺失不影响口径正确性。
final selfMemberProvider = Provider<Member?>((ref) {
  final all = ref.watch(allMembersProvider).valueOrNull ?? const <Member>[];
  for (final member in all) {
    if (member.isSelf) return member;
  }
  return null;
});

/// 「本人」成员 id，供统计口径与 UI 共用。
final selfMemberIdProvider = Provider<int?>(
  (ref) => ref.watch(selfMemberProvider)?.id,
);

/// 按 id 取成员名（用于交易详情/属性行展示）。找不到时返回 null。
final memberNameProvider = Provider.family<String?, int?>((ref, id) {
  if (id == null) return ref.watch(selfMemberProvider)?.name;
  final all = ref.watch(allMembersProvider).valueOrNull ?? const <Member>[];
  for (final member in all) {
    if (member.id == id) return member.name;
  }
  return null;
});

/// 成员账单的时间档位：本月 / 今年 / 全部。
typedef MemberBillScope = ({int ledgerId, String scope});

/// 成员账单页的一次查询结果。
///
/// [rows] 直接来自统计层（已按金额降序），成员名为 null 的行表示交易没有
/// 指定承担人（历史数据），展示时并入「本人」。
class MemberBillResult {
  const MemberBillResult(
      {required this.start, required this.end, required this.rows});

  final DateTime start;
  final DateTime end;
  final List<({int? memberId, double expense, int count})> rows;

  /// 各成员之和。折算规则与首页完全一致，因此它必然等于同区间首页支出。
  double get total => rows.fold(0.0, (sum, row) => sum + row.expense);

  /// 有支出的成员数（并入「本人」之后）。
  int get spenderCount => rows.length;
}

/// 成员账单（按承担人拆分区间支出）。
///
/// 区间口径跟随账本 `monthStartDay`：本月 = 当前周期，今年 = 当年 12 个周期，
/// 全部 = 不限日期。金额折算与 `monthlyTotals` 等合计查询完全一致。
final memberBillProvider =
    FutureProvider.autoDispose.family<MemberBillResult, MemberBillScope>(
        (ref, params) async {
  // 记账/改承担人后靠这个 tick 触发重算。
  ref.watch(statsRefreshProvider);
  final repo = ref.watch(repositoryProvider);
  final ledger = await repo.getLedgerById(params.ledgerId);
  final startDay = ledger?.monthStartDay ?? 1;
  final now = DateTime.now();

  DateTime start, end;
  if (params.scope == 'year') {
    final range = yearRangeFor(now.year, startDay);
    start = range.start;
    end = range.end;
  } else if (params.scope == 'all') {
    start = DateTime(1970);
    end = DateTime(2100);
  } else {
    final range = periodForLabel(now.year, now.month, startDay);
    start = range.start;
    end = range.end;
  }

  final rows = await repo.expenseByMemberInRange(
    ledgerId: params.ledgerId,
    start: start,
    end: end,
  );
  return MemberBillResult(start: start, end: end, rows: rows);
});

