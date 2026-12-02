import 'package:beecount/data/db.dart';
import 'package:beecount/utils/reimbursement_pending_group.dart';
import 'package:flutter_test/flutter_test.dart';

Transaction _tx({
  int id = 1,
  double amount = 100,
  double? nativeAmount,
  required DateTime happenedAt,
}) {
  return Transaction(
    id: id,
    ledgerId: 1,
    type: 'expense',
    amount: amount,
    happenedAt: happenedAt,
    nativeAmount: nativeAmount,
    excludeFromStats: false,
    excludeFromBudget: false,
    reimbursementStatus: 1,
    reimbursedAmount: 0,
  );
}

void main() {
  group('summarizePending', () {
    test('空列表返回零值', () {
      final s = summarizePending(const []);
      expect(s.count, 0);
      expect(s.total, 0);
      expect(s.earliest, isNull);
      expect(s.oldestDays(DateTime(2026, 12, 2)), 0);
    });

    test('单笔：笔数、金额、最早时间', () {
      final s = summarizePending([
        _tx(amount: 1280, happenedAt: DateTime(2026, 12, 1, 9)),
      ]);
      expect(s.count, 1);
      expect(s.total, 1280);
      expect(s.earliest, DateTime(2026, 12, 1, 9));
    });

    test('多笔合计，最早取最小时间而非列表首项', () {
      final s = summarizePending([
        _tx(id: 1, amount: 320, happenedAt: DateTime(2026, 11, 28)),
        _tx(id: 2, amount: 460, happenedAt: DateTime(2026, 11, 20)),
        _tx(id: 3, amount: 68.5, happenedAt: DateTime(2026, 10, 15)),
      ]);
      expect(s.count, 3);
      expect(s.total, 848.5);
      expect(s.earliest, DateTime(2026, 10, 15));
    });

    test('金额优先取 nativeAmount（外币折算口径）', () {
      final s = summarizePending([
        _tx(amount: 100, nativeAmount: 720, happenedAt: DateTime(2026, 12, 1)),
      ]);
      expect(s.total, 720);
    });
  });

  group('oldestDays', () {
    test('同一天为 0', () {
      final s = summarizePending([
        _tx(happenedAt: DateTime(2026, 12, 2, 1)),
      ]);
      expect(s.oldestDays(DateTime(2026, 12, 2, 23)), 0);
    });

    test('按自然日计算，不按 24 小时累加', () {
      final s = summarizePending([
        _tx(happenedAt: DateTime(2026, 11, 28, 23, 59)),
      ]);
      // 11-28 23:59 → 12-02 00:01 不足 4 个 24 小时，但跨 4 个日历日
      expect(s.oldestDays(DateTime(2026, 12, 2, 0, 1)), 4);
    });

    test('未来时间不会返回负数', () {
      final s = summarizePending([
        _tx(happenedAt: DateTime(2026, 12, 10)),
      ]);
      expect(s.oldestDays(DateTime(2026, 12, 2)), 0);
    });
  });

  group('pendingMonthBuckets', () {
    test('只含有数据的月份，且按月倒序', () {
      final buckets = pendingMonthBuckets([
        _tx(id: 1, happenedAt: DateTime(2026, 12, 1)),
        _tx(id: 2, happenedAt: DateTime(2026, 11, 28)),
        _tx(id: 3, happenedAt: DateTime(2026, 11, 20)),
        _tx(id: 4, happenedAt: DateTime(2026, 10, 15)),
      ]);
      expect(buckets.length, 3);
      expect(buckets[0].month, DateTime(2026, 12, 1));
      expect(buckets[0].count, 1);
      expect(buckets[1].month, DateTime(2026, 11, 1));
      expect(buckets[1].count, 2);
      expect(buckets[2].month, DateTime(2026, 10, 1));
      expect(buckets[2].count, 1);
    });

    test('跨年排序正确', () {
      final buckets = pendingMonthBuckets([
        _tx(id: 1, happenedAt: DateTime(2025, 12, 31)),
        _tx(id: 2, happenedAt: DateTime(2026, 1, 1)),
      ]);
      expect(buckets[0].month, DateTime(2026, 1, 1));
      expect(buckets[1].month, DateTime(2025, 12, 1));
    });

    test('空列表返回空', () {
      expect(pendingMonthBuckets(const []), isEmpty);
    });
  });

  group('filterPendingByMonth', () {
    final all = [
      _tx(id: 1, happenedAt: DateTime(2026, 12, 1)),
      _tx(id: 2, happenedAt: DateTime(2026, 11, 28)),
      _tx(id: 3, happenedAt: DateTime(2026, 11, 1)),
    ];

    test('null 表示全部', () {
      expect(filterPendingByMonth(all, null).length, 3);
    });

    test('按年月匹配，忽略日与时分', () {
      final nov = filterPendingByMonth(all, DateTime(2026, 11, 17));
      expect(nov.map((t) => t.id), [2, 3]);
    });

    test('无匹配返回空', () {
      expect(filterPendingByMonth(all, DateTime(2026, 9)), isEmpty);
    });

    test('本月筛选结果与按月汇总一致（全部=各月之和）', () {
      final total = summarizePending(all).total;
      final monthSum = [
        for (final b in pendingMonthBuckets(all))
          summarizePending(filterPendingByMonth(all, b.month)).total,
      ].fold<double>(0, (a, b) => a + b);
      expect(monthSum, closeTo(total, 1e-9));
    });
  });
}
