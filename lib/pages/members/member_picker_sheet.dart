import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:beecount_ui/beecount_ui.dart';

import '../../data/db.dart';
import '../../l10n/app_localizations.dart';
import '../../providers/member_providers.dart';
import 'member_display.dart';
import 'member_manage_page.dart';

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
                leading: _MemberDot(member: self),
                title: Text(self?.name ?? l10n.memberSelf),
                trailing: selectedMemberId == null
                    ? Icon(Icons.check, size: 20, color: primary)
                    : null,
                onTap: () => Navigator.pop(context, const MemberPick(null)),
              ),
              for (final member in others)
                ListTile(
                  leading: _MemberDot(member: member),
                  title: Text(member.name),
                  trailing: selectedMemberId == member.id
                      ? Icon(Icons.check, size: 20, color: primary)
                      : null,
                  onTap: () => Navigator.pop(context, MemberPick(member.id)),
                ),
              // 管理入口压在列表底部：进管理页后返回，本弹层仍开着，
              // 名单已随 stream 刷新，不需要重开弹层。
              Divider(
                height: 1,
                indent: 16,
                endIndent: 16,
                color: Theme.of(context).dividerColor.withValues(alpha: .4),
              ),
              ListTile(
                key: const ValueKey('recording-member-manage'),
                leading: Icon(Icons.settings_outlined,
                    size: 20, color: Theme.of(context).hintColor),
                title: Text(
                  l10n.memberManageTitle,
                  style: TextStyle(
                      fontSize: 15,
                      color: Theme.of(context).colorScheme.onSurface),
                ),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                      builder: (_) => const MemberManagePage()),
                ),
              ),
            ]),
          );
        },
      ),
    ),
  );
}

class _MemberDot extends StatelessWidget {
  const _MemberDot({this.member});

  /// 传 null 表示「本人」记录缺失，用主题色淡底占位。
  final Member? member;

  @override
  Widget build(BuildContext context) {
    final seed = Theme.of(context).colorScheme.primary;
    final dot = member == null
        ? seed.withValues(alpha: .18)
        : memberDotColor(member!, fallback: seed);
    return Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
    );
  }
}
