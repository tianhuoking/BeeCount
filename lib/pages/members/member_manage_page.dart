import 'dart:async';

import 'package:beecount_ui/beecount_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/db.dart';
import '../../data/repositories/exceptions.dart';
import '../../l10n/app_localizations.dart';
import '../../providers/database_providers.dart';
import '../../providers/member_providers.dart';
import '../../services/system/logger_service.dart';
import '../../styles/tokens.dart';
import '../shared/scaffold/widgets/page_scaffold.dart';
import 'member_display.dart';
import 'member_edit_sheet.dart';

/// 承担方成员管理页（需求 R1）。
///
/// 成员是全局名单，与账本无关；停用只影响选择器，不动历史交易归属。
class MemberManagePage extends ConsumerStatefulWidget {
  const MemberManagePage({super.key});

  @override
  ConsumerState<MemberManagePage> createState() => _MemberManagePageState();
}

class _MemberManagePageState extends ConsumerState<MemberManagePage> {
  /// 本地排序副本：拖拽落点必须立刻反映到 UI，不能等数据库 stream 回推。
  List<Member>? _order;
  String _orderSignature = '';

  /// 每个成员的交易笔数（删除占用判断 + 行内副标题）。
  final Map<int, int> _counts = {};
  String _countedSignature = '';

  bool _busy = false;

  /// 以数据库为准同步本地列表；签名不变就不重建，避免拖拽中被回推覆盖。
  void _syncOrder(List<Member> members) {
    final signature = members
        .map((m) =>
            '${m.id}:${m.name}:${m.color}:${m.sortOrder}:${m.isActive ? 1 : 0}')
        .join('|');
    if (signature == _orderSignature) return;
    _orderSignature = signature;
    _order = [...members];
  }

  void _ensureCounts(List<Member> members) {
    final signature = members.map((m) => m.id).join(',');
    if (signature == _countedSignature) return;
    _countedSignature = signature;
    Future.microtask(() async {
      final repo = ref.read(repositoryProvider);
      final next = <int, int>{};
      for (final member in members) {
        next[member.id] = await repo.countTransactionsForMember(member.id);
      }
      if (!mounted) return;
      setState(() {
        _counts
          ..clear()
          ..addAll(next);
      });
    });
  }

  Future<void> _guard(Future<void> Function() action, String failLabel) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } on DuplicateNameException {
      if (mounted) {
        showBeeToast(context, AppLocalizations.of(context).memberNameDuplicate,
            tone: BeeTone.error);
      }
    } on MemberInUseException {
      if (mounted) {
        showBeeToast(
            context, AppLocalizations.of(context).memberDeleteInUseHint,
            tone: BeeTone.error);
      }
    } on SelfMemberProtectedException {
      if (mounted) {
        showBeeToast(
            context, AppLocalizations.of(context).memberSelfProtected,
            tone: BeeTone.error);
      }
    } catch (error, stack) {
      logger.error('MemberManage', failLabel, error, stack);
      if (mounted) {
        showBeeToast(context, AppLocalizations.of(context).commonFailed,
            tone: BeeTone.error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add() async {
    final result = await showMemberEditSheet(context);
    if (result == null || !mounted) return;
    await _guard(
      () => ref.read(repositoryProvider).createMember(
            name: result.name,
            color: result.color,
          ),
      '新增成员失败',
    );
  }

  Future<void> _edit(Member member, {required bool focusName}) async {
    final result = await showMemberEditSheet(context,
        member: member, focusName: focusName);
    if (result == null || !mounted) return;
    await _guard(
      () => ref.read(repositoryProvider).updateMember(
            member.id,
            name: result.name,
            color: result.color,
          ),
      '更新成员失败',
    );
  }

  Future<void> _toggleActive(Member member) async {
    await _guard(
      () => ref
          .read(repositoryProvider)
          .setMemberActive(member.id, isActive: !member.isActive),
      '切换成员启用状态失败',
    );
  }

  Future<void> _delete(Member member) async {
    final l = AppLocalizations.of(context);
    final confirmed = await showBeeSheet<bool>(
      context,
      title: l.memberDeleteTitle,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l.memberDeleteBody(member.name),
                style: TextStyle(
                    fontSize: 14, height: 1.6, color: BeeTokens.textSecondary(context)),
              ),
              const SizedBox(height: 22),
              Row(children: [
                Expanded(
                  child: BeeButton(
                    label: l.commonCancel,
                    kind: BeeButtonKind.secondary,
                    onPressed: () => Navigator.pop(context, false),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: BeeButton(
                    label: l.commonDelete,
                    kind: BeeButtonKind.danger,
                    onPressed: () => Navigator.pop(context, true),
                  ),
                ),
              ]),
              const SizedBox(height: 6),
            ],
          ),
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    await _guard(
      () => ref.read(repositoryProvider).deleteMember(member.id),
      '删除成员失败',
    );
  }

  Future<void> _openMenu(Member member, BuildContext anchorContext) async {
    final l = AppLocalizations.of(context);
    final box = anchorContext.findRenderObject()! as RenderBox;
    final count = _counts[member.id] ?? 0;
    final items = <BeeMenuAction<String>>[
      BeeMenuAction(
        value: 'rename',
        label: l.memberRename,
        icon: const BeeLineIcon('Pencil', size: 18),
      ),
      BeeMenuAction(
        value: 'color',
        label: l.memberColor,
        icon: const BeeLineIcon('Palette', size: 18),
      ),
      // 「本人」不可停用、不可删除，菜单只留编辑两项。
      if (!member.isSelf) ...[
        BeeMenuAction(
          value: 'toggle',
          label: member.isActive ? l.memberDeactivate : l.memberActivate,
          icon: BeeLineIcon(member.isActive ? 'EyeOff' : 'Play', size: 18),
        ),
        BeeMenuAction(
          value: 'delete',
          label: count > 0 ? l.memberDeleteBlocked(count) : l.commonDelete,
          icon: const BeeLineIcon('Trash2', size: 18),
          enabled: count == 0,
          danger: true,
        ),
      ],
    ];
    final action = await showBeeContextMenu<String>(
      context,
      anchor: box.localToGlobal(Offset(box.size.width, box.size.height)),
      items: items,
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'rename':
        await _edit(member, focusName: true);
      case 'color':
        await _edit(member, focusName: false);
      case 'toggle':
        await _toggleActive(member);
      case 'delete':
        await _delete(member);
    }
  }

  void _reorder(int oldIndex, int newIndex) {
    final list = _order;
    if (list == null) return;
    final target = newIndex > oldIndex ? newIndex - 1 : newIndex;
    if (target == oldIndex) return;
    final moved = list.removeAt(oldIndex);
    list.insert(target, moved);
    setState(() {});
    // 顺序一变就提交，避免「改完忘了保存」；失败则整表回滚到数据库顺序。
    unawaited(_guard(() async {
      await ref.read(repositoryProvider).updateMemberSortOrders([
        for (var i = 0; i < list.length; i++)
          (id: list[i].id, sortOrder: i),
      ]);
    }, '保存成员排序失败').then((_) {
      if (!mounted) return;
      // 让数据库推回权威顺序（成功时与本地一致，失败时完成回滚）。
      _orderSignature = '';
    }));
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final members = ref.watch(allMembersProvider);
    return V4PageScaffold(
      body: Column(children: [
        BeePageHeader(
          title: l.memberManageTitle,
          leading: const BackButton(),
          actions: [
            BeeIconButton(
              label: l.memberAdd,
              icon: const BeeLineIcon('Plus'),
              onPressed: _busy ? null : _add,
            ),
          ],
        ),
        Expanded(
          child: members.when(
            skipLoadingOnReload: true,
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (_, __) => Center(
              child: BeeStatus(
                label: l.commonError,
                tone: BeeTone.error,
                action: BeeButton(
                  label: l.v4RecordingRetry,
                  onPressed: () => ref.invalidate(allMembersProvider),
                ),
              ),
            ),
            data: (rows) {
              _syncOrder(rows);
              _ensureCounts(rows);
              final list = _order ?? rows;
              return _buildList(l, list);
            },
          ),
        ),
      ]),
    );
  }

  Widget _buildList(AppLocalizations l, List<Member> list) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    // 提示与「新增成员」不放进 ReorderableListView 的 header/footer：
    // 那两处会被算进可拖拽项序列，末尾容易多出一张空白卡。
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 2, 20, 10),
        child: Text(
          l.memberReorderHint,
          style: TextStyle(
              fontSize: 12,
              height: 1.5,
              color: BeeTokens.textSecondary(context)),
        ),
      ),
      Expanded(
        child: ReorderableListView.builder(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          buildDefaultDragHandles: false,
          itemCount: list.length,
          onReorder: _reorder,
          itemBuilder: (context, index) =>
              _row(l, list[index], index, list.length),
        ),
      ),
      Padding(
        padding: EdgeInsets.fromLTRB(12, 10, 12, bottom + 14),
        child: SizedBox(
          width: double.infinity,
          child: BeeButton(
            label: l.memberAdd,
            icon: const BeeLineIcon('Plus', size: 18),
            kind: BeeButtonKind.secondary,
            onPressed: _busy ? null : _add,
          ),
        ),
      ),
    ]);
  }

  Widget _row(AppLocalizations l, Member member, int index, int total) {
    final dotColor = memberDotColor(
        member, fallback: Theme.of(context).colorScheme.primary);
    final muted = BeeTokens.textSecondary(context);
    final count = _counts[member.id];
    final tags = <Widget>[
      if (member.isSelf) _tag(l.memberSelf, muted: false),
      if (!member.isActive) _tag(l.memberInactiveTag, muted: true),
      if (_isPublic(member)) _tag(l.memberPublicTag, muted: true),
    ];
    final subtitle = [
      count == null ? '…' : l.memberTransactionCount(count),
      if (member.isSelf) l.memberCannotDeactivate,
      if (!member.isActive && !member.isSelf) l.memberInactiveHidden,
    ].join(' · ');
    final first = index == 0;
    final last = index == total - 1;

    // 行与行共用一张卡片的观感：白底连续、行间细线，只有首行上沿、
    // 末行下沿是圆角。拖动重排时每行仍自带完整背景，不会露出缝隙。
    return Container(
      key: ValueKey('member-row-${member.id}'),
      decoration: BoxDecoration(
        color: BeeTokens.surface(context),
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(first ? 18 : 0),
          bottom: Radius.circular(last ? 18 : 0),
        ),
      ),
      child: Column(children: [
        if (!first)
          Divider(
              height: .6,
              thickness: .6,
              indent: 14,
              endIndent: 14,
              color: Theme.of(context).dividerColor.withValues(alpha: .35)),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
          child: Row(children: [
            Opacity(
              opacity: member.isActive ? 1 : .35,
              child: Container(
                width: 26,
                height: 26,
                decoration:
                    BoxDecoration(color: dotColor, shape: BoxShape.circle),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Flexible(
                  child: Text(
                    member.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: member.isActive ? null : muted,
                    ),
                  ),
                ),
                for (final tag in tags) ...[
                  const SizedBox(width: 6),
                  tag,
                ],
              ]),
              const SizedBox(height: 2),
              Text(subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: muted)),
            ],
          ),
        ),
        Builder(
          builder: (anchorContext) => GestureDetector(
            key: ValueKey('member-menu-${member.id}'),
            behavior: HitTestBehavior.opaque,
            onTap: _busy ? null : () => _openMenu(member, anchorContext),
            child: SizedBox(
              width: 36,
              height: 44,
              child: Icon(Icons.more_vert, size: 18, color: muted),
            ),
          ),
        ),
        ReorderableDragStartListener(
          key: ValueKey('member-reorder-${member.id}'),
          index: index,
          child: MouseRegion(
            cursor: SystemMouseCursors.grab,
            child: SizedBox(
              width: 34,
              height: 44,
              child: Icon(Icons.drag_handle, size: 20,
                  color: muted.withValues(alpha: .7)),
            ),
          ),
        ),
            ]),
          ),
        ]),
    );
  }

  /// 「家庭公共」没有专门字段，按约定名识别（改名后不再显示公共标签）。
  bool _isPublic(Member member) => member.name == '家庭公共';

  Widget _tag(String label, {required bool muted}) {
    final primary = Theme.of(context).colorScheme.primary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: muted
            ? BeeTokens.surfaceSecondary(context)
            : primary.withValues(alpha: .18),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: muted ? BeeTokens.textSecondary(context) : primary,
        ),
      ),
    );
  }
}
