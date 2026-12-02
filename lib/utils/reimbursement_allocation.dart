/// 报销到账额按原额比例分摊。
///
/// 契约见 `_工作区\报销记录技术方案.md` 第二节：
/// - 全部换算成"分"(整数)后计算，避免 double 累加产生 0.01 漂移；
/// - 每笔先取下整，剩余的"分"按余数从大到小逐分补齐（最大余数法），
///   而不是全塞给最后一笔 —— 见下方说明；
/// - 各笔之和必须**精确等于** [total]；
/// - 任何一笔的实收都不得超过它自己的原额。
///
/// 为什么不用"最后一笔吃尾差":3 笔原额 0.34 / 0.33 / 0.33、到账 0.99 时,
/// 前两笔下整得 0.33 + 0.32,剩余 0.34 全给第三笔,就超过了它 0.33 的原额。
/// 最大余数法在同样输入下得到 0.33 / 0.33 / 0.33,既不超上限也更均匀。
library;

/// 报销到账额分摊。
///
/// [bases] 各笔原额(账本本位币),顺序由调用方决定并原样返回同序结果。
/// [total] 总到账额,必须满足 `0 < total <= bases 合计`。
///
/// 抛出 [ArgumentError] 的情形:列表为空、含负数、原额合计为 0、
/// `total <= 0`、`total` 超过原额合计。
List<double> allocateByAmount(List<double> bases, double total) {
  if (bases.isEmpty) {
    throw ArgumentError.value(bases, 'bases', '至少需要一笔原额');
  }
  if (bases.any((b) => b < 0)) {
    throw ArgumentError.value(bases, 'bases', '原额不能为负数');
  }

  final cents = [for (final b in bases) (b * 100).round()];
  final baseTotal = cents.fold<int>(0, (sum, c) => sum + c);
  if (baseTotal <= 0) {
    throw ArgumentError.value(bases, 'bases', '原额合计必须大于 0');
  }

  final totalCents = (total * 100).round();
  if (totalCents <= 0) {
    throw ArgumentError.value(total, 'total', '到账额必须大于 0');
  }
  if (totalCents > baseTotal) {
    throw ArgumentError.value(total, 'total', '到账额不能超过原额合计');
  }

  final shares = [for (final c in cents) totalCents * c ~/ baseTotal];
  final remainders = [for (final c in cents) totalCents * c % baseTotal];

  var left = totalCents - shares.fold<int>(0, (sum, s) => sum + s);
  if (left > 0) {
    // 余数大的优先补 1 分;余数相同按下标升序,保证结果稳定可测。
    final order = List<int>.generate(cents.length, (i) => i)
      ..sort((a, b) {
        final byRemainder = remainders[b].compareTo(remainders[a]);
        return byRemainder != 0 ? byRemainder : a.compareTo(b);
      });
    for (final i in order) {
      if (left == 0) break;
      // 已触到自身原额上限的笔不再加,防止实收超过原额。
      if (shares[i] >= cents[i]) continue;
      shares[i] += 1;
      left -= 1;
    }
  }

  return [for (final s in shares) s / 100];
}
