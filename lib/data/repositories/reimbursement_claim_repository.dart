/// 报销记录(到账登记)的数据访问接口。
///
/// 与"报销单/单据体系"的区别:这里没有状态机,一条记录就是一次到账,
/// 生成即完成。交易侧只认 `transactions.reimbursement_claim_id`,
/// 撤销按该列反查,不解析任何备注文本。
library;

/// 报销记录列表项。
class ReimbursementClaimSummary {
  const ReimbursementClaimSummary({
    required this.id,
    required this.receivedAt,
    required this.totalReceived,
    required this.itemCount,
    required this.baseTotal,
    required this.currencyCode,
    required this.amount,
    this.accountId,
    this.accountName,
    this.note,
  });

  final int id;

  /// 到账日期(用户可改,默认登记当天)。
  final DateTime receivedAt;

  /// 总到账额,账本本位币口径。
  final double totalReceived;

  /// 到账币种(ISO 大写),恒等于到账账户币种。
  final String currencyCode;

  /// 总到账额,到账币种原币金额。
  final double amount;

  /// 到账账户;账户被删后为 null。
  final int? accountId;

  /// 到账账户名;查不到(账户已删)时为 null。
  final String? accountName;

  /// 备注,可为空。
  final String? note;

  /// 关联交易笔数。
  final int itemCount;

  /// 关联交易的原额合计(用于展示"未报部分")。
  final double baseTotal;

  /// 未报部分 = 原额合计 - 到账额,不小于 0。
  double get unreportedAmount {
    final diff = baseTotal - totalReceived;
    return diff > 0 ? diff : 0;
  }

  /// 超报差额 = 到账额 - 原额合计,不大于 0;大于 0 时这部分记为收入。
  double get overReceivedAmount {
    final diff = totalReceived - baseTotal;
    return diff > 0 ? diff : 0;
  }
}

/// 报销记录明细行(一笔交易分到多少)。
class ReimbursementClaimLine {
  const ReimbursementClaimLine({
    required this.transactionId,
    required this.happenedAt,
    required this.baseAmount,
    required this.received,
    this.categoryName,
    this.note,
  });

  final int transactionId;
  final DateTime happenedAt;

  /// 该笔原额(账本本位币)。
  final double baseAmount;

  /// 分摊到该笔的实收。
  final double received;

  final String? categoryName;
  final String? note;
}

/// 登记时发现勾选的交易已被改动(比如在别处改成了已报销/被删除)。
///
/// 不做静默跳过:少登记一笔会让到账额与分摊对不上,必须让用户刷新后重来。
class ReimbursementClaimConflictException implements Exception {
  const ReimbursementClaimConflictException(this.message);

  final String message;

  @override
  String toString() => 'ReimbursementClaimConflictException: $message';
}

abstract class ReimbursementClaimRepository {
  /// 登记一次到账:按 [transactionIds] 的原额比例分摊 [totalReceived],
  /// 把这些交易置为已报销并写入实收与记录 id,返回新记录 id。
  ///
  /// 币种口径:[currencyCode] 恒等于 [accountId] 账户币种;[amount] 是该币种
  /// 原币到账额,[totalReceived] 是折账本本位币后的金额,分摊与差额都用它。
  /// 同时在 [accountId] 下生成到账收入流水(不计入收支统计与预算);
  /// 超报时(本位币到账 > 原额合计)额外生成一条计入统计的收入流水。
  ///
  /// 以下情况抛异常并整体回滚:
  /// - [transactionIds] 为空 / 有重复
  /// - 部分交易已不是"报销中"、不属于 [ledgerId] 或不是支出(抛 [ReimbursementClaimConflictException])
  /// - [totalReceived] 或 [amount] 不是正数(抛 [ArgumentError])
  Future<int> createReimbursementClaim({
    required int ledgerId,
    required DateTime receivedAt,
    required double totalReceived,
    required String currencyCode,
    required double amount,
    int? accountId,
    required List<int> transactionIds,
    String? note,
  });

  /// 某账本的报销记录,按到账日期倒序。
  Future<List<ReimbursementClaimSummary>> reimbursementClaims(int ledgerId);

  /// 单条记录的汇总,不存在时返回 null。
  Future<ReimbursementClaimSummary?> reimbursementClaimSummary(int claimId);

  /// 单条记录的明细,按交易 id 升序(与分摊顺序一致)。
  Future<List<ReimbursementClaimLine>> reimbursementClaimLines(int claimId);

  /// 撤销整条记录:关联交易退回报销中、实收清零、解除关联,然后删除记录。
  Future<void> revokeReimbursementClaim(int claimId);
}
