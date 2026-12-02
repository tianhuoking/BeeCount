import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/repositories/reimbursement_claim_repository.dart';
import 'database_providers.dart';
import 'statistics_providers.dart';

/// 某账本的报销记录列表(按到账日期倒序)。
final reimbursementClaimsProvider = FutureProvider.autoDispose
    .family<List<ReimbursementClaimSummary>, int>((ref, ledgerId) async {
  ref.watch(statsRefreshProvider);
  final repo = ref.watch(repositoryProvider);
  return repo.reimbursementClaims(ledgerId);
});

/// 单条记录的汇总(详情页头部)。
final reimbursementClaimSummaryProvider = FutureProvider.autoDispose
    .family<ReimbursementClaimSummary?, int>((ref, claimId) async {
  ref.watch(statsRefreshProvider);
  final repo = ref.watch(repositoryProvider);
  return repo.reimbursementClaimSummary(claimId);
});

/// 单条记录的明细(每笔分摊到多少)。
final reimbursementClaimLinesProvider = FutureProvider.autoDispose
    .family<List<ReimbursementClaimLine>, int>((ref, claimId) async {
  ref.watch(statsRefreshProvider);
  final repo = ref.watch(repositoryProvider);
  return repo.reimbursementClaimLines(claimId);
});
