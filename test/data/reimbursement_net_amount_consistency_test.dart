import 'package:beecount/data/db.dart';
import 'package:beecount/data/repositories/local/local_budget_repository.dart';
import 'package:beecount/data/repositories/local/local_category_repository.dart';
import 'package:beecount/data/repositories/local/local_statistics_repository.dart';
import 'package:beecount/data/repositories/local/local_tag_repository.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

/// 支出口径一致性：所有「支出金额」入口都必须等于个人支出净额。
///
/// 口径定义见 lib/utils/reimbursement_amounts.dart：
/// 报销中计 0、已报销计 max(0, 原额 - 实收)、普通按原额。
/// 这里用同一份数据把统计、预算、日历、分类、标签五个入口跑一遍，
/// 任一处漏改都会让这五个数字互相矛盾。
void main() {
  late BeeDatabase db;
  late LocalStatisticsRepository stats;
  late LocalBudgetRepository budgets;
  late LocalCategoryRepository categories;
  late LocalTagRepository tags;

  const ledgerId = 1;
  const categoryId = 1;
  const tagId = 1;
  final day = DateTime(2026, 12, 2, 10);

  setUp(() async {
    db = BeeDatabase.forTesting(NativeDatabase.memory());
    stats = LocalStatisticsRepository(db);
    budgets = LocalBudgetRepository(db);
    categories = LocalCategoryRepository(db);
    tags = LocalTagRepository(db);

    await db.into(db.ledgers).insert(LedgersCompanion.insert(
          id: const Value(ledgerId),
          name: '默认账本',
        ));
    await db.into(db.categories).insert(CategoriesCompanion.insert(
          id: const Value(categoryId),
          name: '餐饮',
          kind: 'expense',
        ));
    await db.into(db.tags).insert(TagsCompanion.insert(
          id: const Value(tagId),
          name: '差旅',
        ));
    for (final id in [1, 2, 3]) {
      await db.into(db.transactions).insert(TransactionsCompanion.insert(
            id: Value(id),
            ledgerId: ledgerId,
            type: 'expense',
            amount: 0,
            categoryId: const Value(categoryId),
            happenedAt: Value(day),
          ));
      await db.into(db.transactionTags).insert(TransactionTagsCompanion.insert(
            transactionId: id,
            tagId: tagId,
          ));
    }

    Future<void> setTx(int id,
        {required double amount,
        required int status,
        double reimbursed = 0}) async {
      await (db.update(db.transactions)..where((t) => t.id.equals(id))).write(
        TransactionsCompanion(
          amount: Value(amount),
          reimbursementStatus: Value(status),
          reimbursedAmount: Value(reimbursed),
          nativeAmount: Value(amount),
        ),
      );
    }

    await setTx(1, amount: 100, status: 1); // 报销中，个人支出 0
    await setTx(2, amount: 200, status: 2, reimbursed: 120); // 已报销，个人 80
    await setTx(3, amount: 30, status: 0); // 普通，个人 30
  });

  tearDown(() async => db.close());

  // 0 + 80 + 30
  const expected = 110.0;

  test('统计口径：本月支出为净额', () async {
    final (income, expense) = await stats.totalsInRange(
      ledgerId: ledgerId,
      start: DateTime(2026, 12, 1),
      end: DateTime(2027, 1, 1),
    );
    expect(income, 0);
    expect(expense, expected);
  });

  test('预算用量为净额', () async {
    final budgetId = await db.into(db.budgets).insert(
          BudgetsCompanion.insert(
            ledgerId: ledgerId,
            type: const Value('total'),
            amount: 1000,
          ),
        );
    final usage = await budgets.getBudgetUsage(budgetId, day);
    expect(usage.used, expected);
  });

  // 日历按日合计用 strftime(...,'localtime') 分日，Windows 内置 sqlite3 不支持
  // localtime 修饰符（返回 null），本项改由真机验证：首页当日分组头的支出数
  // 应与本月支出同为净额。

  test('分类汇总为净额', () async {
    final summary = await categories.getCategorySummary(categoryId);
    expect(summary.totalCount, 3);
    expect(summary.totalAmount, expected);
  });

  test('标签统计为净额', () async {
    final tagStats = await tags.getTagStats(tagId);
    expect(tagStats.expense, expected);
  });
}
