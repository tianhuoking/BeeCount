import '../data/db.dart';
import 'reimbursement_amounts.dart';

/// 成员（承担方）统计口径。
///
/// **合计口径自 v39 起为「全部成员」**：首页本月支出/结余、预算占用、图表、
/// Agent 汇总、小组件都直接用 [all]，不再按承担人过滤 —— 配偶、孩子、家庭
/// 公共花掉的钱同样是这个月花掉的钱。
///
/// [personal] 与 [member] 只服务成员统计页：那一页需要把总额拆到每个人头上，
/// 其中「本人」这一行要把 `member_id` 为 NULL 的存量交易算进来。
///
/// 与报销净额是两层过滤:本层回答"这笔记给谁",金额多少由
/// [personalExpenseAmount] 决定。
sealed class MemberScope {
  const MemberScope();

  /// 该笔交易是否落在本范围内。
  bool includes(Transaction t);

  /// 合计口径:所有成员的支出都计入，首页与预算都用它。
  ///
  /// 注意这与 [personal] 是两回事 —— 「全部」包含他人承担的支出,
  /// 「个人」排除;不能用传 null 来表达这个区别。
  static const MemberScope all = AllMembersScope();

  /// 「本人」名下:未指定承担人（NULL）或承担人是「本人」。
  ///
  /// 只在成员统计页里给「本人」那一行用,不参与任何合计。
  static MemberScope personal(int? selfMemberId) =>
      PersonalMemberScope(selfMemberId);

  /// 指定某个成员。需同时给 [selfMemberId],用于把 NULL 归到本人名下。
  static MemberScope member(int memberId, {required int? selfMemberId}) =>
      SpecificMemberScope(memberId, selfMemberId);
}

class AllMembersScope extends MemberScope {
  const AllMembersScope();

  @override
  bool includes(Transaction t) => true;
}

class PersonalMemberScope extends MemberScope {
  const PersonalMemberScope(this.selfMemberId);

  /// 「本人」成员 id。库内缺失时为 null,此时只认 NULL 归属。
  final int? selfMemberId;

  @override
  bool includes(Transaction t) {
    // 成员维度只作用于支出:收入/转账口径不受影响。
    if (t.type != 'expense') return true;
    final id = t.memberId;
    if (id == null) return true;
    return selfMemberId != null && id == selfMemberId;
  }
}

class SpecificMemberScope extends MemberScope {
  const SpecificMemberScope(this.memberId, this.selfMemberId);

  final int memberId;
  final int? selfMemberId;

  @override
  bool includes(Transaction t) {
    if (t.type != 'expense') return false;
    final id = t.memberId;
    if (id == null) return selfMemberId != null && memberId == selfMemberId;
    return id == memberId;
  }
}

/// 该笔计入本范围的支出金额。
///
/// 范围内 → 报销净额口径（[personalExpenseAmount]）；范围外 → 0。
double scopedExpense(Transaction t, MemberScope scope) =>
    scope.includes(t) ? personalExpenseAmount(t) : 0;

/// SQL 聚合里判定"这笔支出归到本人名下"的条件片段（成员统计页专用）。
///
/// [param] 是绑定变量占位符（如 `?4`），值应为本人成员 id，库内缺失时传 -1
/// （`member_id IS NULL` 分支仍保证存量数据被计入）。
/// [column] 允许带表别名，如 `t.member_id`。
///
/// 合计口径（首页/预算/图表）**不要**再用这个条件 —— 见 [MemberScope.all]。
String personalExpenseSqlCondition(String param, {String column = 'member_id'}) =>
    '($column IS NULL OR $column = $param)';

/// 同上，但把本人 id 作为**整数字面量**直接拼进 SQL。
///
/// 用于不便追加绑定变量的场景（例如 AI 查询里 WHERE 段用裸 `?` 自动编号，
/// 新插一个占位符会打乱编号）。[selfMemberId] 必须是数据库取出的 int，
/// 缺失时传 -1：`= -1` 永不命中，`IS NULL` 分支仍保证存量数据被计入。
String personalExpenseSqlLiteralCondition(int selfMemberId,
        {String column = 'member_id'}) =>
    '($column IS NULL OR $column = $selfMemberId)';
