import 'package:beecount/data/db.dart';
import 'package:beecount/data/repositories/local/local_repository.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

/// 洞察页（M5）按承担成员筛选的口径。
///
/// 硬约束：
/// 1. `memberId == null` 时与改动前逐字一致（回归防线）；
/// 2. 指定成员时金额 = 该成员名下按报销折算后的净额；
/// 3. `includeUnassigned` 只给「本人」开，把 member_id 为 NULL 的存量并进去；
/// 4. 笔数在指定成员时只数净额 > 0 的笔，与成员账单页同名成员一致。
void main() {
  late BeeDatabase db;
  late LocalRepository repo;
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
    int? categoryId,
    int status = 0,
    double reimbursed = 0,
    String note = '',
  }) async {
    final member = memberId == null ? 'NULL' : '$memberId';
    final category = categoryId == null ? 'NULL' : '$categoryId';
    await db.customStatement(
      '''INSERT INTO transactions(
          ledger_id,type,amount,native_amount,currency_code,category_id,
          happened_at,note,exclude_from_stats,exclude_from_budget,
          reimbursement_status,reimbursed_amount,member_id)
        VALUES(1,'$type',$amount,NULL,'CNY',$category,$at,'$note',0,0,$status,$reimbursed,$member)''',
    );
  }

  setUp(() async {
    db = BeeDatabase.forTesting(NativeDatabase.memory());
    repo = LocalRepository(db);
    await db.customStatement(
        "INSERT INTO ledgers(id,name,currency) VALUES(1,'洞察筛选账本','CNY')");
    await db.customStatement('DELETE FROM members');
    selfId = await insertMember('本人', isSelf: true, sort: 0);
    spouseId = await insertMember('配偶', sort: 1);
    publicId = await insertMember('家庭公共', sort: 2);
  });

  tearDown(() => db.close());

  /// 合计 810：100 未指定、50 本人、200 配偶、400 公共、60 报销中(0)、
  /// 90 已报销 30(净 60)。
  Future<void> seed() async {
    await insertTx(amount: 100, note: '未指定');
    await insertTx(amount: 50, memberId: selfId);
    await insertTx(amount: 200, memberId: spouseId);
    await insertTx(amount: 400, memberId: publicId);
    await insertTx(amount: 60, memberId: spouseId, status: 1, note: '报销中');
    await insertTx(
        amount: 90, memberId: spouseId, status: 2, reimbursed: 30, note: '已报销');
  }

  double sumOf(List<({DateTime day, double total})> rows) =>
      rows.fold<double>(0, (s, r) => s + r.total);

  test('未指定成员时与合计口径一致（回归防线）', () async {
    await seed();
    final days = await repo.totalsByDay(
        ledgerId: 1, type: 'expense', start: start, end: end);
    expect(sumOf(days), 810);
    final (_, total) =
        await repo.totalsInRange(ledgerId: 1, start: start, end: end);
    expect(sumOf(days), total);
    // 合计笔数保持原始笔数口径（含报销中），不受成员过滤影响。
    final count = await repo.countByTypeInRange(
        ledgerId: 1, type: 'expense', start: start, end: end);
    expect(count, 6);
  });

  test('指定成员只算该成员，报销中记 0、已报销记净额', () async {
    await seed();
    final days = await repo.totalsByDay(
        ledgerId: 1,
        type: 'expense',
        start: start,
        end: end,
        memberId: spouseId);
    expect(sumOf(days), 260);
  });

  test('「本人」开 includeUnassigned 后把未指定交易并进来', () async {
    await seed();
    final withNull = await repo.totalsByDay(
        ledgerId: 1,
        type: 'expense',
        start: start,
        end: end,
        memberId: selfId,
        includeUnassigned: true);
    expect(sumOf(withNull), 150);

    final withoutNull = await repo.totalsByDay(
        ledgerId: 1,
        type: 'expense',
        start: start,
        end: end,
        memberId: selfId);
    expect(sumOf(withoutNull), 50);
  });

  test('其他成员不允许把未指定交易算进去', () async {
    await seed();
    final days = await repo.totalsByDay(
        ledgerId: 1,
        type: 'expense',
        start: start,
        end: end,
        memberId: publicId,
        includeUnassigned: true);
    // 即便误传 includeUnassigned，publicId 也不是本人，NULL 不计入。
    expect(sumOf(days), 400);
  });

  test('分类统计与笔数同样按成员过滤', () async {
    await seed();
    final cats = await repo.totalsByCategoryWithHierarchy(
        ledgerId: 1,
        type: 'expense',
        start: start,
        end: end,
        memberId: spouseId);
    expect(cats.fold<double>(0, (s, c) => s + c.total), 260);

    final spouseCount = await repo.countByTypeInRange(
        ledgerId: 1,
        type: 'expense',
        start: start,
        end: end,
        memberId: spouseId);
    // 200 与 90-30=60 净额>0 共 2 笔；60 报销中记 0 不计。
    expect(spouseCount, 2);

    final selfCount = await repo.countByTypeInRange(
        ledgerId: 1,
        type: 'expense',
        start: start,
        end: end,
        memberId: selfId,
        includeUnassigned: true);
    expect(selfCount, 2);
  });

  test('各成员（含未指定）之和等于合计', () async {
    await seed();
    final (_, total) =
        await repo.totalsInRange(ledgerId: 1, start: start, end: end);
    double sum = 0;
    for (final id in [selfId, spouseId, publicId]) {
      final rows = await repo.totalsByDay(
          ledgerId: 1, type: 'expense', start: start, end: end, memberId: id);
      sum += sumOf(rows);
    }
    // 未指定的 100 单独兜底
    final unassigned = await repo.expenseByMemberInRange(
        ledgerId: 1, start: start, end: end);
    final nullRow = unassigned.where((r) => r.memberId == null);
    sum += nullRow.isEmpty ? 0 : nullRow.first.expense;
    expect(sum, total);
  });

  test('收入不受成员筛选影响', () async {
    await insertTx(type: 'income', amount: 5000, note: '工资');
    await insertTx(amount: 100, memberId: spouseId);
    // 收入行 member_id 为 NULL，指定成员时不应被算成该成员的支出。
    final incomeCount = await repo.countByTypeInRange(
        ledgerId: 1,
        type: 'income',
        start: start,
        end: end,
        memberId: spouseId);
    expect(incomeCount, 0);
    final expenseCount = await repo.countByTypeInRange(
        ledgerId: 1,
        type: 'expense',
        start: start,
        end: end,
        memberId: spouseId);
    expect(expenseCount, 1);
  });
}
