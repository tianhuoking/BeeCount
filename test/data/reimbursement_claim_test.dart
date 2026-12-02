import 'package:beecount/data/db.dart';
import 'package:beecount/data/repositories/local/local_reimbursement_claim_repository.dart';
import 'package:beecount/data/repositories/reimbursement_claim_repository.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

/// 报销记录（到账登记）的库级测试：登记、分摊落库、到账收入流水、
/// 超报差额、撤销回滚、冲突与非法金额。
void main() {
  late BeeDatabase db;
  late LocalReimbursementClaimRepository repo;

  setUp(() async {
    db = BeeDatabase.forTesting(NativeDatabase.memory());
    repo = LocalReimbursementClaimRepository(db);
  });

  tearDown(() async => db.close());

  Future<int> addTx({
    int ledgerId = 1,
    String type = 'expense',
    double amount = 100,
    DateTime? happenedAt,
    int status = 1,
    double? nativeAmount,
    int? categoryId,
    String? note,
  }) {
    return db.into(db.transactions).insert(TransactionsCompanion.insert(
          ledgerId: ledgerId,
          type: type,
          amount: amount,
          happenedAt: Value(happenedAt ?? DateTime(2026, 11, 20)),
          reimbursementStatus: Value(status),
          nativeAmount: Value(nativeAmount),
          categoryId: Value(categoryId),
          note: Value(note),
        ));
  }

  Future<int> addAccount({String name = '招行', String currency = 'CNY'}) {
    return db.into(db.accounts).insert(AccountsCompanion.insert(
          ledgerId: 1,
          name: name,
          currency: Value(currency),
        ));
  }

  Future<List<Transaction>> allTx() => db.select(db.transactions).get();

  Future<List<Transaction>> expenseTx() =>
      (db.select(db.transactions)..where((t) => t.type.equals('expense')))
          .get();

  Future<List<Transaction>> incomeTx() =>
      (db.select(db.transactions)..where((t) => t.type.equals('income'))).get();

  test('登记到账：按原额比例分摊，状态与实收落库', () async {
    final a = await addTx(amount: 320, happenedAt: DateTime(2026, 11, 28));
    final b = await addTx(amount: 460, happenedAt: DateTime(2026, 11, 20));
    final c = await addTx(amount: 180, happenedAt: DateTime(2026, 10, 15));
    final account = await addAccount();

    final claimId = await repo.createReimbursementClaim(
      ledgerId: 1,
      receivedAt: DateTime(2026, 12, 2),
      totalReceived: 720,
      currencyCode: 'CNY',
      amount: 720,
      accountId: account,
      transactionIds: [b, a, c], // 故意乱序，分摊必须按 id 升序
      note: '12月到账',
    );

    final rows = await allTx();
    final byId = {for (final t in rows) t.id: t};
    expect(byId[a]!.reimbursementStatus, 2);
    expect(byId[a]!.reimbursedAmount, closeTo(240, 1e-9));
    expect(byId[b]!.reimbursedAmount, closeTo(345, 1e-9));
    expect(byId[c]!.reimbursedAmount, closeTo(135, 1e-9));
    expect(byId[a]!.reimbursementClaimId, claimId);
    expect(byId[b]!.reimbursementClaimId, claimId);
    expect(byId[c]!.reimbursementClaimId, claimId);
    expect(
        byId[a]!.reimbursedAmount +
            byId[b]!.reimbursedAmount +
            byId[c]!.reimbursedAmount,
        closeTo(720, 1e-9));

    final summary = await repo.reimbursementClaimSummary(claimId);
    expect(summary, isNotNull);
    expect(summary!.itemCount, 3);
    expect(summary.baseTotal, closeTo(960, 1e-9));
    expect(summary.unreportedAmount, closeTo(240, 1e-9));
    expect(summary.overReceivedAmount, 0);
    expect(summary.note, '12月到账');
    expect(summary.receivedAt, DateTime(2026, 12, 2));
    expect(summary.accountId, account);
    expect(summary.accountName, '招行');
    expect(summary.currencyCode, 'CNY');
    expect(summary.amount, 720);
  });

  test('到账生成收入流水：进账户但不计入收支统计', () async {
    final a = await addTx(amount: 300);
    final account = await addAccount(name: '招行');

    await repo.createReimbursementClaim(
      ledgerId: 1,
      receivedAt: DateTime(2026, 12, 2),
      totalReceived: 240,
      currencyCode: 'CNY',
      amount: 240,
      accountId: account,
      transactionIds: [a],
      note: '报销到账',
    );

    final incomes = await incomeTx();
    expect(incomes, hasLength(1));
    final income = incomes.single;
    expect(income.amount, closeTo(240, 1e-9));
    expect(income.nativeAmount, closeTo(240, 1e-9));
    expect(income.accountId, account);
    expect(income.currencyCode, 'CNY');
    expect(income.excludeFromStats, isTrue);
    expect(income.excludeFromBudget, isTrue);
    expect(income.reimbursementClaimId, isNotNull);
    expect(income.note, '报销到账');
    // 支出侧仍按净额统计：原额 300 - 实收 240 = 60
    final expenses = await expenseTx();
    expect(expenses.single.reimbursedAmount, closeTo(240, 1e-9));
  });

  test('超报：等额部分不入统计，超出部分单记一条收入', () async {
    final a = await addTx(amount: 200);
    final b = await addTx(amount: 220);
    final account = await addAccount(name: '招行', currency: 'CNY');

    final claimId = await repo.createReimbursementClaim(
      ledgerId: 1,
      receivedAt: DateTime(2026, 12, 2),
      totalReceived: 500,
      currencyCode: 'CNY',
      amount: 500,
      accountId: account,
      transactionIds: [a, b],
    );

    // 两笔全额结清
    final expenses = {for (final t in await expenseTx()) t.id: t};
    expect(expenses[a]!.reimbursedAmount, closeTo(200, 1e-9));
    expect(expenses[b]!.reimbursedAmount, closeTo(220, 1e-9));

    final incomes = await incomeTx();
    expect(incomes, hasLength(2));
    final counted = incomes.where((t) => !t.excludeFromStats).toList();
    final excluded = incomes.where((t) => t.excludeFromStats).toList();
    expect(counted.single.nativeAmount, closeTo(80, 1e-9));
    expect(excluded.single.nativeAmount, closeTo(420, 1e-9));
    // 账户入账合计 = 实收原币，一分不差
    expect(
      incomes.fold<double>(0, (s, t) => s + t.amount),
      closeTo(500, 1e-9),
    );

    final summary = await repo.reimbursementClaimSummary(claimId);
    expect(summary!.overReceivedAmount, closeTo(80, 1e-9));
    expect(summary.unreportedAmount, 0);
    // 收入流水不能计入笔数与原额
    expect(summary.itemCount, 2);
    expect(summary.baseTotal, closeTo(420, 1e-9));
  });

  test('外币到账：按汇率折本位币，账户按原币入账', () async {
    final a = await addTx(amount: 200);
    final b = await addTx(amount: 220);
    final usd = await addAccount(name: '美元卡', currency: 'USD');

    final claimId = await repo.createReimbursementClaim(
      ledgerId: 1,
      receivedAt: DateTime(2026, 12, 2),
      totalReceived: 420, // 60 USD × 7.0
      currencyCode: 'USD',
      amount: 60,
      accountId: usd,
      transactionIds: [a, b],
    );

    final income = (await incomeTx()).single;
    expect(income.currencyCode, 'USD');
    expect(income.amount, closeTo(60, 1e-9));
    expect(income.nativeAmount, closeTo(420, 1e-9));
    expect(income.accountId, usd);
    expect(income.excludeFromStats, isTrue);

    final summary = await repo.reimbursementClaimSummary(claimId);
    expect(summary!.currencyCode, 'USD');
    expect(summary.amount, closeTo(60, 1e-9));
    expect(summary.totalReceived, closeTo(420, 1e-9));
  });

  test('外币超报：两条流水原币合计等于实收原币', () async {
    final a = await addTx(amount: 420);
    final usd = await addAccount(name: '美元卡', currency: 'USD');

    await repo.createReimbursementClaim(
      ledgerId: 1,
      receivedAt: DateTime(2026, 12, 2),
      totalReceived: 455, // 65 USD × 7.0
      currencyCode: 'USD',
      amount: 65,
      accountId: usd,
      transactionIds: [a],
    );

    final incomes = await incomeTx();
    expect(incomes, hasLength(2));
    expect(incomes.fold<double>(0, (s, t) => s + t.amount), closeTo(65, 1e-9));
    final counted = incomes.where((t) => !t.excludeFromStats).single;
    expect(counted.nativeAmount, closeTo(35, 1e-9));
  });

  test('撤销：交易退回报销中、实收清零、收入流水删除、记录删除', () async {
    final a = await addTx(amount: 200);
    final b = await addTx(amount: 100);
    final account = await addAccount();
    final claimId = await repo.createReimbursementClaim(
      ledgerId: 1,
      receivedAt: DateTime(2026, 12, 2),
      totalReceived: 240,
      currencyCode: 'CNY',
      amount: 240,
      accountId: account,
      transactionIds: [a, b],
    );
    expect(await incomeTx(), hasLength(1));

    await repo.revokeReimbursementClaim(claimId);

    for (final t in await expenseTx()) {
      expect(t.reimbursementStatus, 1);
      expect(t.reimbursedAmount, 0);
      expect(t.reimbursementClaimId, isNull);
    }
    expect(await incomeTx(), isEmpty);
    expect(await repo.reimbursementClaimSummary(claimId), isNull);
    expect(await repo.reimbursementClaims(1), isEmpty);
  });

  test('撤销不存在的记录是幂等的，不动任何交易', () async {
    await addTx(amount: 50);
    await repo.revokeReimbursementClaim(9999);
    final rows = await allTx();
    expect(rows.single.reimbursementStatus, 1);
  });

  test('到账额非正数：抛错且不留记录', () async {
    final a = await addTx(amount: 100);

    await expectLater(
      repo.createReimbursementClaim(
        ledgerId: 1,
        receivedAt: DateTime(2026, 12, 2),
        totalReceived: 0,
        currencyCode: 'CNY',
        amount: 0,
        transactionIds: [a],
      ),
      throwsArgumentError,
    );

    expect(await repo.reimbursementClaims(1), isEmpty);
    expect(await incomeTx(), isEmpty);
  });

  test('勾选里混入非「报销中」的交易：抛冲突且整批回滚', () async {
    final pending = await addTx(amount: 100);
    final done = await addTx(amount: 100, status: 2);

    await expectLater(
      repo.createReimbursementClaim(
        ledgerId: 1,
        receivedAt: DateTime(2026, 12, 2),
        totalReceived: 200,
        currencyCode: 'CNY',
        amount: 200,
        transactionIds: [pending, done],
      ),
      throwsA(isA<ReimbursementClaimConflictException>()),
    );

    expect(await repo.reimbursementClaims(1), isEmpty);
    expect(await incomeTx(), isEmpty);
    final rows = await allTx();
    final byId = {for (final t in rows) t.id: t};
    expect(byId[pending]!.reimbursementStatus, 1);
    expect(byId[pending]!.reimbursementClaimId, isNull);
  });

  test('勾选里混入其他账本的交易：抛冲突', () async {
    final mine = await addTx(amount: 100);
    final other = await addTx(amount: 100, ledgerId: 2);

    await expectLater(
      repo.createReimbursementClaim(
        ledgerId: 1,
        receivedAt: DateTime(2026, 12, 2),
        totalReceived: 200,
        currencyCode: 'CNY',
        amount: 200,
        transactionIds: [mine, other],
      ),
      throwsA(isA<ReimbursementClaimConflictException>()),
    );
  });

  test('原额取 native_amount 优先于 amount', () async {
    final a = await addTx(amount: 100, nativeAmount: 700); // 外币折算后 700
    final b = await addTx(amount: 300, nativeAmount: null);

    final claimId = await repo.createReimbursementClaim(
      ledgerId: 1,
      receivedAt: DateTime(2026, 12, 2),
      totalReceived: 500,
      currencyCode: 'CNY',
      amount: 500,
      transactionIds: [a, b],
    );

    final rows = {for (final t in await expenseTx()) t.id: t};
    // 基准 700 : 300 → 350 : 150
    expect(rows[a]!.reimbursedAmount, closeTo(350, 1e-9));
    expect(rows[b]!.reimbursedAmount, closeTo(150, 1e-9));
    final summary = await repo.reimbursementClaimSummary(claimId);
    expect(summary!.baseTotal, closeTo(1000, 1e-9));
  });

  test('明细按交易 id 升序返回，含分类名', () async {
    final categoryId = await db.into(db.categories).insert(
          CategoriesCompanion.insert(name: '办公用品', kind: 'expense'),
        );
    final a = await addTx(amount: 100, categoryId: categoryId, note: '键盘');
    final b = await addTx(amount: 100);

    final claimId = await repo.createReimbursementClaim(
      ledgerId: 1,
      receivedAt: DateTime(2026, 12, 2),
      totalReceived: 200,
      currencyCode: 'CNY',
      amount: 200,
      transactionIds: [b, a],
    );

    final lines = await repo.reimbursementClaimLines(claimId);
    expect(lines.map((l) => l.transactionId).toList(), [a, b]);
    expect(lines.first.categoryName, '办公用品');
    expect(lines.first.note, '键盘');
    expect(lines.first.received, closeTo(100, 1e-9));
  });

  test('记录列表按到账日期倒序', () async {
    final t1 = await addTx(amount: 100);
    final t2 = await addTx(amount: 100);
    await repo.createReimbursementClaim(
      ledgerId: 1,
      receivedAt: DateTime(2026, 11, 18),
      totalReceived: 100,
      currencyCode: 'CNY',
      amount: 100,
      transactionIds: [t1],
    );
    await repo.createReimbursementClaim(
      ledgerId: 1,
      receivedAt: DateTime(2026, 12, 2),
      totalReceived: 100,
      currencyCode: 'CNY',
      amount: 100,
      transactionIds: [t2],
    );

    final claims = await repo.reimbursementClaims(1);
    expect(claims.map((c) => c.receivedAt).toList(),
        [DateTime(2026, 12, 2), DateTime(2026, 11, 18)]);
    expect(await repo.reimbursementClaims(2), isEmpty);
  });
}
