import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/db.dart';
import 'database_providers.dart';

/// 全部成员（含已停用），按 `sortOrder` 排序。
///
/// 成员是**全局名单**，不按账本隔离；切换账本不重建。
/// 与共享账本的协作成员（`LedgerMembers`）无关，不要混用。
final allMembersProvider = StreamProvider<List<Member>>((ref) {
  final repo = ref.watch(repositoryProvider);
  return repo.watchAllMembers();
});

/// 启用中的成员：记账页选择器用（停用成员不出现在选择列表）。
final activeMembersProvider = Provider<List<Member>>((ref) {
  final all = ref.watch(allMembersProvider).valueOrNull ?? const <Member>[];
  return all.where((m) => m.isActive).toList(growable: false);
});

/// 「本人」成员。库内缺失时返回 null —— 统计口径把 `member_id` 为 NULL 的交易
/// 也视为本人，所以缺失不影响口径正确性。
final selfMemberProvider = Provider<Member?>((ref) {
  final all = ref.watch(allMembersProvider).valueOrNull ?? const <Member>[];
  for (final member in all) {
    if (member.isSelf) return member;
  }
  return null;
});

/// 「本人」成员 id，供统计口径与 UI 共用。
final selfMemberIdProvider = Provider<int?>(
  (ref) => ref.watch(selfMemberProvider)?.id,
);

/// 按 id 取成员名（用于交易详情/属性行展示）。找不到时返回 null。
final memberNameProvider = Provider.family<String?, int?>((ref, id) {
  if (id == null) return ref.watch(selfMemberProvider)?.name;
  final all = ref.watch(allMembersProvider).valueOrNull ?? const <Member>[];
  for (final member in all) {
    if (member.id == id) return member.name;
  }
  return null;
});
