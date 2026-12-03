import 'package:beecount/data/db.dart';
import 'package:beecount/data/repositories/local/local_statistics_repository.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

/// 真实 SQLite 下的成员口径验证。
///
/// 重点不是单个函数,而是**聚合 SQL 能否正确执行** —— 统计/月度/年度/
/// 垫付这几处把成员条件拼进了 SQL 字符串,语法错误只有跑起来才暴露。
void main() {
  late BeeDatabase db;
  late LocalStatisticsRepository stats;
  late int selfId;
  late int spouseId;

  final day = DateTime(2026, 12, 4, 12);
  final at = day.millisecondsSinceEpoch ~/ 1000;

  Future<int> insertMember(String name, {bool isSelf = false, int sort = 0}) async {
    await db.customStatement(
        "INSERT INTO members(name,is_self,sort_order,is_active) VALUES('$name',${isSelf ? 1 : 0},$sort,1)");
    final row = await db
        .customSelect("SELECT id FROM members WHERE name = '$name'")
        .getSingle();
    return row.data['id'] as int;
  }

  Future<void> insertTx({
    String type = 'expense',
    double amount = 100,
    int? memberId,
    int status = 0,
    double reimbursed = 0,
    String note = '',
  }) async {
    final member = memberId == null ? 'NULL' : '$memberId';
    await db.customStatement(
      '''INSERT INTO transactions(
          ledger_id,type,amount,native_amount,currency_code,happened_at,note,
          exclude_from_stats,exclude_from_budget,
          reimbursement_status,reimbursed_amount,member_id)
        VALUES(1,'$type',$amount,NULL,'CNY',$at,'$note',0,0,$status,$reimbursed,$member)''',
    );
  }

  setUp(() async {
    db = BeeDatabase.forTesting(NativeDatabase.memory());
    stats = LocalStatisticsRepository(db);
    await db.customStatement(
        "INSERT INTO ledgers(id,name,currency) VALUES(1,'成员口径账本','CNY')");

    // 清掉可能由 seed 写入的预设成员,保证 id 可预期。
    await db.customStatement('DELETE FROM members');
    selfId = await insertMember('本人', isSelf: true, sort: 0);
    spouseId = await insertMember('配偶', sort: 1);
    await insertMember('家庭公共', sort: 2);
  });

  tearDown(() => db.close());

  group('聚合 SQL 可执行且口径正确', () {
    setUp(() async {
      await insertTx(amount: 100, note: '未指定=本人');
      await insertTx(amount: 50, memberId: selfId, note: '本人');
      await insertTx(amount: 200, memberId: spouseId, note: '配偶');
      await insertTx(amount: 300, memberId: spouseId, note: '配偶2');
      await insertTx(amount: 1000, type: 'income', note: '工资');
    });

    test('monthlyTotals 只算本人承担', () async {
      final r = await stats.monthlyTotals(
          ledgerId: 1, month: DateTime(2026, 12));
      expect(r.$2, 150); // 100 + 50,配偶那两笔排除
      expect(r.$1, 1000); // 收入不受成员影响
    });

    test('totalsInRange 只算本人承担', () async {
      final r = await stats.totalsInRange(
        ledgerId: 1,
        start: DateTime(2026, 12, 1),
        end: DateTime(2027, 1, 1),
      );
      expect(r.$2, 150);
      expect(r.$1, 1000);
    });

    test('yearlyTotals 只算本人承担', () async {
      final r = await stats.yearlyTotals(ledgerId: 1, year: 2026);
      expect(r.$2, 150);
      expect(r.$1, 1000);
    });

    test('分类聚合只算本人承担', () async {
      final rows = await stats.totalsByCategory(
        ledgerId: 1,
        type: 'expense',
        start: DateTime(2026, 12, 1),
        end: DateTime(2027, 1, 1),
      );
      final total = rows.fold<double>(0, (acc, r) => acc + r.total);
      expect(total, 150);
    });

    test('按日汇总只算本人承担', () async {
      final rows = await stats.totalsByDay(
        ledgerId: 1,
        type: 'expense',
        start: DateTime(2026, 12, 1),
        end: DateTime(2026, 12, 6),
      );
      final total = rows.fold<double>(0, (acc, r) => acc + r.total);
      expect(total, 150);
    });

    test('按年序列只算本人承担', () async {
      final rows = await stats.totalsByYearSeries(ledgerId: 1, type: 'expense');
      expect(rows.length, 1);
      expect(rows.first.total, 150);
    });

    test('区间按月/按年两处只算本人承担', () async {
      final byMonth = await stats.totalsByMonthInRange(
        ledgerId: 1,
        type: 'expense',
        start: DateTime(2026, 12, 1),
        end: DateTime(2027, 1, 1),
      );
      expect(byMonth.fold<double>(0, (a, r) => a + r.total), 150);

      final byYear = await stats.totalsByYearInRange(
        ledgerId: 1,
        type: 'expense',
        start: DateTime(2026, 1, 1),
        end: DateTime(2027, 1, 1),
      );
      expect(byYear.fold<double>(0, (a, r) => a + r.total), 150);
    });
  });

  group('与报销净额叠加', () {
    test('报销中的垫付只算本人承担', () async {
      await insertTx(amount: 500, status: 1, note: '垫付-本人');
      await insertTx(amount: 700, status: 1, memberId: spouseId, note: '垫付-配偶');

      final pending = await stats.advancePendingInRange(
        ledgerId: 1,
        start: DateTime(2026, 12, 1),
        end: DateTime(2027, 1, 1),
      );
      expect(pending, 500);

      final monthly = await stats.monthlyTotals(
          ledgerId: 1, month: DateTime(2026, 12));
      expect(monthly.$2, 0); // 报销中不计入个人支出
    });

    test('他人承担 + 已报销部分收回：都不进个人支出', () async {
      await insertTx(
          amount: 400, memberId: spouseId, status: 2, reimbursed: 100);
      final monthly = await stats.monthlyTotals(
          ledgerId: 1, month: DateTime(2026, 12));
      expect(monthly.$2, 0);
    });

    test('本人承担 + 已报销部分收回：只计自担部分', () async {
      await insertTx(amount: 400, memberId: selfId, status: 2, reimbursed: 100);
      final monthly = await stats.monthlyTotals(
          ledgerId: 1, month: DateTime(2026, 12));
      expect(monthly.$2, 300);
    });

    test('区间按月/按年聚合同样扣净额', () async {
      await insertTx(amount: 400, status: 2, reimbursed: 100); // 本人，自担 300
      await insertTx(amount: 600, status: 1); // 本人垫付中，计 0
      await insertTx(amount: 700, memberId: spouseId); // 他人承担，计 0

      final byMonth = await stats.totalsByMonthInRange(
        ledgerId: 1,
        type: 'expense',
        start: DateTime(2026, 12, 1),
        end: DateTime(2027, 1, 1),
      );
      expect(byMonth.fold<double>(0, (a, r) => a + r.total), 300);

      final byYear = await stats.totalsByYearInRange(
        ledgerId: 1,
        type: 'expense',
        start: DateTime(2026, 1, 1),
        end: DateTime(2027, 1, 1),
      );
      expect(byYear.fold<double>(0, (a, r) => a + r.total), 300);
    });
  });
}
