import '../db.dart' show Category, Transaction;

/// 统计Repository接口
/// 定义统计相关的所有数据操作
abstract class StatisticsRepository {
  /// 按分类统计（指定时间范围和类型）
  Future<List<({int? id, String name, String? icon, double total})>> totalsByCategory({
    required int ledgerId,
    required String type,
    required DateTime start,
    required DateTime end,
  });

  /// 以下按分类 / 按天 / 按月 / 按年的统计都支持按承担成员过滤：
  ///
  /// [memberId] 为 null（默认）时不过滤，与改动前行为完全一致。
  /// [includeUnassigned] 为 true 时把 `member_id` 为 NULL 的存量交易一并
  /// 计入——「本人」这一项需要它，其他成员不能开。
  ///
  /// 只影响支出；收入与转账不受成员维度约束。

  /// 按分类统计（支持二级分类展开）
  Future<List<({int? id, String name, String? icon, int? parentId, int level, double total})>>
      totalsByCategoryWithHierarchy({
    required int ledgerId,
    required String type,
    required DateTime start,
    required DateTime end,
    int? memberId,
    bool includeUnassigned = false,
  });

  /// 按天统计（指定时间范围和类型）
  Future<List<({DateTime day, double total})>> totalsByDay({
    required int ledgerId,
    required String type,
    required DateTime start,
    required DateTime end,
    int? memberId,
    bool includeUnassigned = false,
  });

  /// 按月统计（指定年份和类型）
  ///
  /// [month] 为周期标签,约定传 DateTime(year, month, 1);实际范围由账本
  /// monthStartDay 决定:[y-m-起始日, y-(m+1)-起始日)。
  /// 返回的 12 桶为周期标签月,范围 = 账本起始日定义的
  /// [当年1月周期起点, 次年1月周期起点)。
  Future<List<({DateTime month, double total})>> totalsByMonth({
    required int ledgerId,
    required String type,
    required int year,
    int? memberId,
    bool includeUnassigned = false,
  });

  /// 按年统计（所有年份，指定类型）
  Future<List<({int year, double total})>> totalsByYearSeries({
    required int ledgerId,
    required String type,
    int? memberId,
    bool includeUnassigned = false,
  });

  /// 按自然月统计（指定任意半开时间范围 [start, end) 和类型）
  Future<List<({DateTime month, double total})>> totalsByMonthInRange({
    required int ledgerId,
    required String type,
    required DateTime start,
    required DateTime end,
    int? memberId,
    bool includeUnassigned = false,
  });

  /// 按自然年统计（指定任意半开时间范围 [start, end) 和类型）
  Future<List<({int year, double total})>> totalsByYearInRange({
    required int ledgerId,
    required String type,
    required DateTime start,
    required DateTime end,
    int? memberId,
    bool includeUnassigned = false,
  });

  /// 获取指定时间范围的收支总额
  Future<(double income, double expense)> totalsInRange({
    required int ledgerId,
    required DateTime start,
    required DateTime end,
  });

  /// 获取指定月份的收支总额
  ///
  /// [month] 为周期标签,约定传 DateTime(year, month, 1);实际范围由账本
  /// monthStartDay 决定:[y-m-起始日, y-(m+1)-起始日)。
  Future<(double income, double expense)> monthlyTotals({
    required int ledgerId,
    required DateTime month,
  });

  /// 获取指定年份的收支总额
  Future<(double income, double expense)> yearlyTotals({
    required int ledgerId,
    required int year,
  });

  /// 按承担成员统计区间内支出（成员账单页）。
  ///
  /// 金额折算规则与 [totalsInRange] / [monthlyTotals] / [yearlyTotals]
  /// 逐字一致（报销中记 0、已报销记 amount - reimbursed_amount），因此
  /// 各成员金额之和必然等于同区间首页「本月支出」，页面无需再做对齐。
  ///
  /// [memberId] 为 null 表示该交易没有指定承担人（历史数据），页面按
  /// 「本人」展示。只统计支出，收入不参与。
  /// 返回按金额降序，金额为 0 的成员不在结果里。
  Future<List<({int? memberId, double expense, int count})>>
      expenseByMemberInRange({
    required int ledgerId,
    required DateTime start,
    required DateTime end,
  });


  /// 垫付待报销金额（仅 reimbursement_status=1 的支出，账本本位币口径）。
  ///
  /// 这部分既不计入支出也不计入收入，月报在支出下方单列展示。
  /// 账户余额不受影响，仍按原始流水计算。
  Future<double> advancePendingInRange({
    required int ledgerId,
    required DateTime start,
    required DateTime end,
  });

  /// 全部「报销中」的支出笔，按发生时间倒序。
  ///
  /// 过滤条件与 [advancePendingInRange] 完全一致，只是不限定日期区间，
  /// 因此"全部口径 = 各月口径之和"这条恒等式成立。按月筛选在调用侧完成。
  Future<List<Transaction>> pendingReimbursementTransactions(int ledgerId);

  /// §7 共享账本:返回该账本的 SharedLedgerCategories 行转 synthetic
  /// db.Category 索引(key = syntheticIdForSyncId(syncId))。统计页拿
  /// 这个 map 给 totalsByCategory 返回的 negative id 配上图标 / 自定义
  /// 图标路径。单人账本返回空 map。
  Future<Map<int, Category>> getSharedSyntheticCategoriesForLedger(
      int ledgerId);
}
