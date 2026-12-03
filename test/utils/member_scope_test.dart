import 'package:beecount/data/db.dart';
import 'package:beecount/utils/member_scope.dart';
import 'package:beecount/utils/reimbursement_amounts.dart';
import 'package:flutter_test/flutter_test.dart';

/// 库内固定值：1 = 本人，2 = 配偶，3 = 孩子。
const _selfId = 1;
const _spouseId = 2;
const _childId = 3;

Transaction _tx({
  String type = 'expense',
  double amount = 100,
  double? nativeAmount,
  int status = 0,
  double reimbursed = 0,
  int? memberId,
}) =>
    Transaction(
      id: 1,
      ledgerId: 1,
      type: type,
      amount: amount,
      happenedAt: DateTime(2026, 12, 4),
      excludeFromStats: false,
      excludeFromBudget: false,
      currencyCode: nativeAmount == null ? null : 'USD',
      nativeAmount: nativeAmount,
      reimbursementStatus: status,
      reimbursedAmount: reimbursed,
      memberId: memberId,
    );

void main() {
  group('个人口径', () {
    final personal = MemberScope.personal(_selfId);

    test('未指定承担人（NULL）计入', () {
      expect(scopedExpense(_tx(), personal), 100);
    });

    test('承担人是本人，计入', () {
      expect(scopedExpense(_tx(memberId: _selfId), personal), 100);
    });

    test('承担人是配偶，不计入', () {
      expect(scopedExpense(_tx(memberId: _spouseId), personal), 0);
    });

    test('承担人是家庭公共（普通成员），不计入', () {
      // 家庭公共没有特殊标记，按普通成员处理。
      expect(scopedExpense(_tx(memberId: 5), personal), 0);
    });

    test('收入不受成员维度影响', () {
      expect(
        scopedExpense(_tx(type: 'income', memberId: _spouseId), personal),
        100,
      );
    });

    test('转账不受成员维度影响', () {
      expect(
        scopedExpense(_tx(type: 'transfer', memberId: _spouseId), personal),
        100,
      );
    });

    test('库内无本人记录时，只认 NULL', () {
      final noSelf = MemberScope.personal(null);
      expect(scopedExpense(_tx(), noSelf), 100);
      expect(scopedExpense(_tx(memberId: _selfId), noSelf), 0);
    });
  });

  group('全部成员口径', () {
    test('任何承担人都计入', () {
      expect(scopedExpense(_tx(), MemberScope.all), 100);
      expect(scopedExpense(_tx(memberId: _spouseId), MemberScope.all), 100);
      expect(scopedExpense(_tx(memberId: _childId), MemberScope.all), 100);
    });
  });

  group('指定成员口径', () {
    final child = MemberScope.member(_childId, selfMemberId: _selfId);

    test('匹配该成员的交易计入', () {
      expect(scopedExpense(_tx(memberId: _childId), child), 100);
    });

    test('其他成员与未指定的交易排除', () {
      expect(scopedExpense(_tx(memberId: _spouseId), child), 0);
      expect(scopedExpense(_tx(), child), 0);
    });

    test('指定本人时，NULL 归到本人名下', () {
      final self = MemberScope.member(_selfId, selfMemberId: _selfId);
      expect(scopedExpense(_tx(), self), 100);
      expect(scopedExpense(_tx(memberId: _selfId), self), 100);
      expect(scopedExpense(_tx(memberId: _spouseId), self), 0);
    });
  });

  group('与报销净额叠加', () {
    final personal = MemberScope.personal(_selfId);

    test('报销中 × 他人承担：仍是 0，不重复扣减', () {
      expect(
        scopedExpense(
          _tx(
            memberId: _childId,
            status: ReimbursementStatus.pending,
            amount: 200,
          ),
          personal,
        ),
        0,
      );
    });

    test('已报销部分收回 × 本人承担：只计自担部分', () {
      expect(
        scopedExpense(
          _tx(status: ReimbursementStatus.done, reimbursed: 60),
          personal,
        ),
        40,
      );
    });

    test('外币：按 native_amount 计', () {
      expect(
        scopedExpense(_tx(amount: 700, nativeAmount: 100), personal),
        100,
      );
    });
  });

  group('SQL 条件片段', () {
    test('包含 NULL 分支与参数占位符', () {
      final sql = personalExpenseSqlCondition('?4');
      expect(sql, contains('member_id IS NULL'));
      expect(sql, contains('?4'));
    });
  });
}
