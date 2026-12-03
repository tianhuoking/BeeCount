import 'package:beecount/data/db.dart';
import 'package:beecount/data/repositories/local/local_statistics_repository.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

/// 成员账单的按成员拆分口径。
///
/// 硬约束（页面验收也依赖它）：拆分行之和 == 同区间合计支出。两者共用
/// 同一套报销折算（报销中记 0、已报销记 amount - reimbursed_amount）。
void main() {
  late BeeDatabase db;
  late LocalStatisticsRepository stats;
  late int selfId;
  late int spouseId;
  late int publicId;

  final at = DateTime(2026, 12, 4, 12).millisecondsSinceEpoch ~/ 1000;
  final start = DateTime(2026, 12, 1);
  final end = DateTime(2027, 1, 1);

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
        "INSERT INTO ledgers(id,name,currency) VALUES(1,'成员账单账本','CNY')");
    await db.customStatement('DELETE FROM members');
    selfId = await insertMember('本人', isSelf: true, sort: 0);
    spouseId = await insertMember('配偶', sort: 1);
    publicId = await insertMember('家庭公共', sort: 2);
  });

  tearDown(() => db.close());

  test('按成员拆分金额与笔数，未指定承担人单独成一行', () async {
    await insertTx(amount: 100, note: '未指定');
    await insertTx(amount: 50, memberId: selfId);
    await insertTx(amount: 200, memberId: spouseId);
    await insertTx(amount: 300, memberId: spouseId);
    await insertTx(amount: 400, memberId: publicId);

    final rows = await stats.expenseByMemberInRange(
        ledgerId: 1, start: start, end: end);
    final byId = {for (final r in rows) r.memberId: r};

    expect(byId[null]!.expense, 100);
    expect(byId[null]!.count, 1);
    expect(byId[selfId]!.expense, 50);
    expect(byId[spouseId]!.expense, 500);
    expect(byId[spouseId]!.count, 2);
    expect(byId[publicId]!.expense, 400);
  });

  test('各行之和等于同区间合计支出', () async {
    await insertTx(amount: 100);
    await insertTx(amount: 50, memberId: selfId);
    await insertTx(amount: 200, memberId: spouseId);
    await insertTx(amount: 400, memberId: publicId);

    final rows = await stats.expenseByMemberInRange(
        ledgerId: 1, start: start, end: end);
    final sum = rows.fold<double>(0, (s, r) => s + r.expense);
    final (_, total) =
        await stats.totalsInRange(ledgerId: 1, start: start, end: end);
    expect(sum, total);
    expect(sum, 750);
  });

  test('报销中记 0、已报销记实付差额，全额报销的成员不占一行', () async {
    await insertTx(amount: 200, memberId: spouseId, status: 2, reimbursed: 120);
    await insertTx(amount: 45, memberId: publicId, status: 2, reimbursed: 45);
    await insertTx(amount: 100, memberId: selfId, status: 1);

    final rows = await stats.expenseByMemberInRange(
        ledgerId: 1, start: start, end: end);

    // 只有配偶那一笔还剩 80 元的自付部分。
    expect(rows.length, 1);
    expect(rows.single.memberId, spouseId);
    expect(rows.single.expense, 80);
    // 笔数与金额同口径：报销中、全额已报销的两笔不计数。
    expect(rows.single.count, 1);

    final (_, total) =
        await stats.totalsInRange(ledgerId: 1, start: start, end: end);
    expect(total, 80);
  });

  test('排除不计收支的流水，收入不参与拆分', () async {
    await insertTx(amount: 100, memberId: selfId);
    await insertTx(amount: 500, type: 'income', memberId: selfId);
    await db.customStatement(
        'UPDATE transactions SET exclude_from_stats = 1 WHERE amount = 100');

    final rows = await stats.expenseByMemberInRange(
        ledgerId: 1, start: start, end: end);
    expect(rows, isEmpty);
  });

  test('按金额降序返回', () async {
    await insertTx(amount: 100, memberId: selfId);
    await insertTx(amount: 400, memberId: spouseId);
    await insertTx(amount: 250, memberId: publicId);

    final rows = await stats.expenseByMemberInRange(
        ledgerId: 1, start: start, end: end);
    expect(rows.map((r) => r.expense).toList(), [400, 250, 100]);
  });
}
