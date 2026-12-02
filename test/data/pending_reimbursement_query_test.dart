import 'package:beecount/data/db.dart';
import 'package:beecount/data/repositories/local/local_statistics_repository.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

/// 「垫付待报销」查询的库级测试。
///
/// 单元测试只覆盖了纯函数聚合，这里验证 SQL 过滤条件本身：
/// 口径一旦和 `advancePendingInRange` 不一致，"全部 = 各月之和"就不成立。
void main() {
  late BeeDatabase db;
  late LocalStatisticsRepository repo;

  setUp(() async {
    db = BeeDatabase.forTesting(NativeDatabase.memory());
    repo = LocalStatisticsRepository(db);
  });

  tearDown(() async => db.close());

  Future<void> addTx({
    required int ledgerId,
    required String type,
    required double amount,
    required DateTime happenedAt,
    int status = 0,
    bool excludeFromStats = false,
    double? nativeAmount,
  }) async {
    await db.into(db.transactions).insert(TransactionsCompanion.insert(
          ledgerId: ledgerId,
          type: type,
          amount: amount,
          happenedAt: Value(happenedAt),
          reimbursementStatus: Value(status),
          excludeFromStats: Value(excludeFromStats),
          nativeAmount: Value(nativeAmount),
        ));
  }

  test('只返回本账本、报销中、计入统计的支出，按时间倒序', () async {
    // 命中
    await addTx(
        ledgerId: 1,
        type: 'expense',
        amount: 100,
        happenedAt: DateTime(2026, 10, 15),
        status: 1);
    await addTx(
        ledgerId: 1,
        type: 'expense',
        amount: 1280,
        happenedAt: DateTime(2026, 12, 1),
        status: 1);
    // 不该命中
    await addTx(
        ledgerId: 1,
        type: 'expense',
        amount: 30,
        happenedAt: DateTime(2026, 12, 2),
        status: 0); // 非报销
    await addTx(
        ledgerId: 1,
        type: 'expense',
        amount: 200,
        happenedAt: DateTime(2026, 12, 2),
        status: 2); // 已报销
    await addTx(
        ledgerId: 1,
        type: 'income',
        amount: 500,
        happenedAt: DateTime(2026, 12, 2),
        status: 1); // 收入不参与
    await addTx(
        ledgerId: 1,
        type: 'expense',
        amount: 66,
        happenedAt: DateTime(2026, 12, 2),
        status: 1,
        excludeFromStats: true); // 不计入收支
    await addTx(
        ledgerId: 2,
        type: 'expense',
        amount: 999,
        happenedAt: DateTime(2026, 12, 2),
        status: 1); // 别的账本

    final rows = await repo.pendingReimbursementTransactions(1);

    expect(rows.length, 2);
    expect(rows.first.amount, 1280); // 12-01 在 10-15 之前
    expect(rows.last.amount, 100);
  });

  test('空账本返回空列表', () async {
    expect(await repo.pendingReimbursementTransactions(1), isEmpty);
  });

  test('合计金额优先取 nativeAmount', () async {
    await addTx(
        ledgerId: 1,
        type: 'expense',
        amount: 100,
        nativeAmount: 720,
        happenedAt: DateTime(2026, 12, 1),
        status: 1);

    final rows = await repo.pendingReimbursementTransactions(1);
    final total = rows.fold<double>(
        0, (sum, t) => sum + (t.nativeAmount ?? t.amount));
    expect(total, 720);
  });

  test('全部口径 = 各月口径之和（与 advancePendingInRange 一致）', () async {
    for (final month in [10, 11, 12]) {
      await addTx(
          ledgerId: 1,
          type: 'expense',
          amount: 100.0 * month,
          happenedAt: DateTime(2026, month, 10),
          status: 1);
    }

    final all = await repo.pendingReimbursementTransactions(1);
    final allTotal = all.fold<double>(
        0, (sum, t) => sum + (t.nativeAmount ?? t.amount));

    var monthSum = 0.0;
    for (final month in [10, 11, 12]) {
      monthSum += await repo.advancePendingInRange(
        ledgerId: 1,
        start: DateTime(2026, month, 1),
        end: DateTime(2026, month + 1, 1),
      );
    }

    expect(allTotal, closeTo(monthSum, 1e-9));
    expect(allTotal, 100.0 * (10 + 11 + 12));
  });
}
