import 'package:drift/drift.dart';

import '../../db.dart';
import '../../../utils/reimbursement_allocation.dart';
import '../reimbursement_claim_repository.dart';

/// 报销记录(到账登记)的 Drift 实现。
///
/// 所有写操作都在单个事务里完成:登记要么整批成功,要么一笔都不动。
///
/// 口径(2026-12-02 V1.2):
/// - 支出侧:报销中计 0,已到账计 max(0, 原额 - 实收)
/// - 到账侧:在所选账户生成收入流水,带 excludeFromStats/excludeFromBudget,
///   账户余额真实增加但不算收入
/// - 超报:本位币到账 > 原额合计时,等额部分仍不入统计,超出部分单独记收入
class LocalReimbursementClaimRepository
    implements ReimbursementClaimRepository {
  LocalReimbursementClaimRepository(this.db);

  final BeeDatabase db;

  static const double _eps = 1e-9;
  static const String _incomeNotePrefix = '报销到账';

  @override
  Future<int> createReimbursementClaim({
    required int ledgerId,
    required DateTime receivedAt,
    required double totalReceived,
    required String currencyCode,
    required double amount,
    int? accountId,
    required List<int> transactionIds,
    String? note,
  }) async {
    if (transactionIds.isEmpty) {
      throw ArgumentError.value(
          transactionIds, 'transactionIds', '至少要选一笔待报销支出');
    }
    final uniqueIds = transactionIds.toSet().toList(growable: false);
    if (uniqueIds.length != transactionIds.length) {
      throw ArgumentError.value(transactionIds, 'transactionIds', '交易 id 不能重复');
    }
    if (!(totalReceived > 0) || !(amount > 0)) {
      throw ArgumentError.value(totalReceived, 'totalReceived', '到账金额必须大于 0');
    }

    return db.transaction(() async {
      final rows = await (db.select(db.transactions)
            ..where((t) =>
                t.id.isIn(uniqueIds) &
                t.ledgerId.equals(ledgerId) &
                t.type.equals('expense')))
          .get();

      if (rows.length != uniqueIds.length) {
        throw const ReimbursementClaimConflictException(
            '部分交易已被删除或状态已变化，请刷新后再登记');
      }
      if (rows.any((t) => t.reimbursementStatus != 1)) {
        throw const ReimbursementClaimConflictException('部分交易已不是「报销中」，请刷新后再登记');
      }

      // 分摊顺序固定按交易 id 升序,与详情页展示顺序一致,结果可复现。
      final sorted = [...rows]..sort((a, b) => a.id.compareTo(b.id));
      final bases = [
        for (final t in sorted) t.nativeAmount ?? t.amount,
      ];
      final baseTotal = bases.fold<double>(0, (sum, v) => sum + v);

      // 超报(本位币到账 > 原额合计)时每笔全额结清,差额另记收入;
      // 否则按比例分摊(非法金额/超限由 allocateByAmount 抛 ArgumentError)。
      final overReceived = totalReceived - baseTotal;
      final List<double> shares =
          overReceived > _eps ? bases : allocateByAmount(bases, totalReceived);

      final claimId = await db.into(db.reimbursementClaims).insert(
            ReimbursementClaimsCompanion.insert(
              ledgerId: ledgerId,
              receivedAt: receivedAt,
              totalReceived: totalReceived,
              currencyCode: currencyCode.toUpperCase(),
              amount: amount,
              accountId: Value(accountId),
              createdAt: DateTime.now(),
              note: Value(note),
            ),
          );

      final incomeNote = (note == null || note.trim().isEmpty)
          ? '$_incomeNotePrefix：${sorted.length} 笔'
          : note.trim();
      final currency = currencyCode.toUpperCase();

      if (overReceived > _eps) {
        // 等额部分:原币按比例拆分,差值用减法保证两笔合计精确等于 amount。
        final matchedNative = baseTotal;
        final matchedAmount = _round2(amount * matchedNative / totalReceived);
        final extraAmount = _round2(amount - matchedAmount);

        await _insertIncome(
          ledgerId: ledgerId,
          claimId: claimId,
          accountId: accountId,
          currencyCode: currency,
          amount: matchedAmount,
          nativeAmount: matchedNative,
          happenedAt: receivedAt,
          note: incomeNote,
          countInStats: false,
        );
        await _insertIncome(
          ledgerId: ledgerId,
          claimId: claimId,
          accountId: accountId,
          currencyCode: currency,
          amount: extraAmount,
          nativeAmount: overReceived,
          happenedAt: receivedAt,
          note: '$incomeNote（超报差额）',
          countInStats: true,
        );
      } else {
        await _insertIncome(
          ledgerId: ledgerId,
          claimId: claimId,
          accountId: accountId,
          currencyCode: currency,
          amount: amount,
          nativeAmount: totalReceived,
          happenedAt: receivedAt,
          note: incomeNote,
          countInStats: false,
        );
      }

      for (var i = 0; i < sorted.length; i++) {
        await (db.update(db.transactions)
              ..where((t) => t.id.equals(sorted[i].id)))
            .write(TransactionsCompanion(
          reimbursementStatus: const Value(2),
          reimbursedAmount: Value(shares[i]),
          reimbursementClaimId: Value(claimId),
        ));
      }

      return claimId;
    });
  }

  /// 到账收入流水。账户余额按 [amount](原币)变动;统计按 [nativeAmount]。
  Future<void> _insertIncome({
    required int ledgerId,
    required int claimId,
    required int? accountId,
    required String currencyCode,
    required double amount,
    required double nativeAmount,
    required DateTime happenedAt,
    required String note,
    required bool countInStats,
  }) async {
    await db.into(db.transactions).insert(
          TransactionsCompanion.insert(
            ledgerId: ledgerId,
            type: 'income',
            amount: amount,
            currencyCode: Value(currencyCode),
            nativeAmount: Value(nativeAmount),
            accountId: Value(accountId),
            happenedAt: Value(happenedAt),
            note: Value(note),
            excludeFromStats: Value(!countInStats),
            excludeFromBudget: Value(!countInStats),
            reimbursementClaimId: Value(claimId),
          ),
        );
  }

  @override
  Future<List<ReimbursementClaimSummary>> reimbursementClaims(
      int ledgerId) async {
    final rows = await (db.select(db.reimbursementClaims)
          ..where((c) => c.ledgerId.equals(ledgerId))
          ..orderBy([
            (c) => OrderingTerm.desc(c.receivedAt),
            (c) => OrderingTerm.desc(c.id),
          ]))
        .get();
    if (rows.isEmpty) return const [];

    final agg = await _aggregateFor(rows.map((c) => c.id).toList());
    final names = await _accountNames([
      for (final c in rows) c.accountId,
    ]);
    return [
      for (final c in rows)
        ReimbursementClaimSummary(
          id: c.id,
          receivedAt: c.receivedAt,
          totalReceived: c.totalReceived,
          currencyCode: c.currencyCode,
          amount: c.amount,
          accountId: c.accountId,
          accountName: c.accountId == null ? null : names[c.accountId],
          note: c.note,
          itemCount: agg[c.id]?.$1 ?? 0,
          baseTotal: agg[c.id]?.$2 ?? 0,
        ),
    ];
  }

  @override
  Future<ReimbursementClaimSummary?> reimbursementClaimSummary(
      int claimId) async {
    final claim = await (db.select(db.reimbursementClaims)
          ..where((c) => c.id.equals(claimId)))
        .getSingleOrNull();
    if (claim == null) return null;

    final agg = await _aggregateFor([claimId]);
    final names = await _accountNames([claim.accountId]);
    return ReimbursementClaimSummary(
      id: claim.id,
      receivedAt: claim.receivedAt,
      totalReceived: claim.totalReceived,
      currencyCode: claim.currencyCode,
      amount: claim.amount,
      accountId: claim.accountId,
      accountName: claim.accountId == null ? null : names[claim.accountId],
      note: claim.note,
      itemCount: agg[claimId]?.$1 ?? 0,
      baseTotal: agg[claimId]?.$2 ?? 0,
    );
  }

  @override
  Future<List<ReimbursementClaimLine>> reimbursementClaimLines(
      int claimId) async {
    // 只取被结清的支出;到账收入流水同样挂着 claim_id,必须按 type 排除。
    final rows = await (db.select(db.transactions)
          ..where((t) =>
              t.reimbursementClaimId.equals(claimId) & t.type.equals('expense'))
          ..orderBy([(t) => OrderingTerm.asc(t.id)]))
        .get();
    if (rows.isEmpty) return const [];

    final categoryIds =
        rows.map((t) => t.categoryId).whereType<int>().toSet().toList();
    final categoryNames = <int, String>{};
    if (categoryIds.isNotEmpty) {
      final cats = await (db.select(db.categories)
            ..where((c) => c.id.isIn(categoryIds)))
          .get();
      for (final c in cats) {
        categoryNames[c.id] = c.name;
      }
    }

    return [
      for (final t in rows)
        ReimbursementClaimLine(
          transactionId: t.id,
          happenedAt: t.happenedAt,
          baseAmount: t.nativeAmount ?? t.amount,
          received: t.reimbursedAmount,
          categoryName:
              t.categoryId == null ? null : categoryNames[t.categoryId],
          note: t.note,
        ),
    ];
  }

  @override
  Future<void> revokeReimbursementClaim(int claimId) {
    return db.transaction(() async {
      final claim = await (db.select(db.reimbursementClaims)
            ..where((c) => c.id.equals(claimId)))
          .getSingleOrNull();
      // 已不存在则视为已撤销,保证重复点击/重放不报错。
      if (claim == null) return;

      // 先删到账收入流水(账户余额随之回滚),再退支出,顺序不能反:
      // 收入行同样挂着 claim_id,留在后面会被下面的 UPDATE 改成"报销中"。
      await (db.delete(db.transactions)
            ..where((t) =>
                t.reimbursementClaimId.equals(claimId) &
                t.type.equals('income')))
          .go();

      await (db.update(db.transactions)
            ..where((t) =>
                t.reimbursementClaimId.equals(claimId) &
                t.type.equals('expense')))
          .write(const TransactionsCompanion(
        reimbursementStatus: Value(1),
        reimbursedAmount: Value(0),
        reimbursementClaimId: Value(null),
      ));

      await (db.delete(db.reimbursementClaims)
            ..where((c) => c.id.equals(claimId)))
          .go();
    });
  }

  /// 一次查出多条记录的 (笔数, 原额合计),避免每条记录一次查询。
  /// 只统计支出:到账收入流水也带 claim_id,不能计入笔数与原额。
  Future<Map<int, (int, double)>> _aggregateFor(List<int> claimIds) async {
    final result = await db.customSelect(
      "SELECT reimbursement_claim_id AS cid, COUNT(*) AS cnt, "
      'COALESCE(SUM(COALESCE(native_amount, amount)), 0) AS base_total '
      "FROM transactions WHERE type = 'expense' "
      'AND reimbursement_claim_id IN ('
      '${List.filled(claimIds.length, '?').join(',')}) '
      'GROUP BY reimbursement_claim_id',
      variables: [for (final id in claimIds) Variable.withInt(id)],
      readsFrom: {db.transactions},
    ).get();
    return {
      for (final row in result)
        row.read<int>('cid'): (
          row.read<int>('cnt'),
          row.read<double>('base_total'),
        ),
    };
  }

  Future<Map<int, String>> _accountNames(List<int?> ids) async {
    final valid = ids.whereType<int>().toSet().toList();
    if (valid.isEmpty) return const {};
    final rows =
        await (db.select(db.accounts)..where((a) => a.id.isIn(valid))).get();
    return {for (final a in rows) a.id: a.name};
  }

  static double _round2(double v) => (v * 100).round() / 100;
}
