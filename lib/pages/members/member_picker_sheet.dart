import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:beecount_ui/beecount_ui.dart';

import '../../l10n/app_localizations.dart';
import '../../providers/member_providers.dart';

/// 承担方选择结果。
///
/// [memberId] 为 null 表示「本人」（仓库存 NULL，与 v38 存量数据同语义）；
/// 返回 null 整体的 Future 表示用户取消。
class MemberPick {
  const MemberPick(this.memberId);

  final int? memberId;
}

/// 底部弹层选择承担方。样式与「报销三态」「标签选择」一致：单选项 + 当前打勾。
Future<MemberPick?> showMemberPicker(
  BuildContext context, {
  required int? selectedMemberId,
}) {
  final l10n = AppLocalizations.of(context);
  return showBeeSheet<MemberPick>(
    context,
    title: l10n.memberTitle,
    child: SafeArea(
      top: false,
      child: Consumer(
        builder: (context, ref, _) {
          final active = ref.watch(activeMembersProvider);
          final self = ref.watch(selfMemberProvider);
          final primary = Theme.of(context).colorScheme.primary;
          final others = [
            for (final member in active)
              if (!member.isSelf) member,
          ];
          return SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              ListTile(
                leading: _MemberDot(color: self?.color),
                title: Text(self?.name ?? l10n.memberSelf),
                trailing: selectedMemberId == null
                    ? Icon(Icons.check, size: 20, color: primary)
                    : null,
                onTap: () => Navigator.pop(context, const MemberPick(null)),
              ),
              for (final member in others)
                ListTile(
                  leading: _MemberDot(color: member.color),
                  title: Text(member.name),
                  trailing: selectedMemberId == member.id
                      ? Icon(Icons.check, size: 20, color: primary)
                      : null,
                  onTap: () => Navigator.pop(context, MemberPick(member.id)),
                ),
            ]),
          );
        },
      ),
    ),
  );
}

class _MemberDot extends StatelessWidget {
  const _MemberDot({this.color});

  final int? color;

  @override
  Widget build(BuildContext context) {
    final seed = Theme.of(context).colorScheme.primary;
    return Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        color: color != null ? Color(color!) : seed.withValues(alpha: .18),
        shape: BoxShape.circle,
      ),
    );
  }
}
