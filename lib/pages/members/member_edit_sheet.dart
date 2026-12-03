import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:beecount_ui/beecount_ui.dart';

import '../../data/db.dart';
import '../../l10n/app_localizations.dart';
import '../../providers/member_providers.dart';
import '../../styles/tokens.dart';
import 'member_display.dart';

/// 新增 / 改名 / 换颜色共用的弹层结果。写入数据库由调用方负责。
class MemberEditResult {
  const MemberEditResult({required this.name, required this.color});

  final String name;
  final int color;
}

/// 打开成员编辑弹层。[member] 为 null 表示新增。
///
/// [focusName] 为 false 时（菜单里点「换颜色」）不抢焦点，键盘不弹出，
/// 用户点色块后直接保存即可。
Future<MemberEditResult?> showMemberEditSheet(
  BuildContext context, {
  Member? member,
  bool focusName = true,
}) {
  final l = AppLocalizations.of(context);
  return showBeeSheet<MemberEditResult>(
    context,
    title: member == null ? l.memberAdd : l.memberEdit,
    child: _MemberEditBody(member: member, focusName: focusName),
  );
}

class _MemberEditBody extends ConsumerStatefulWidget {
  const _MemberEditBody({this.member, required this.focusName});

  final Member? member;
  final bool focusName;

  @override
  ConsumerState<_MemberEditBody> createState() => _MemberEditBodyState();
}

class _MemberEditBodyState extends ConsumerState<_MemberEditBody> {
  late final TextEditingController _nameCtrl = TextEditingController(
    text: widget.member?.name ?? '',
  );
  late int _color = widget.member?.color ?? _firstFreeColor();
  late bool _duplicate = false;
  bool _saving = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  int _firstFreeColor() {
    final used = {
      for (final m in ref.read(allMembersProvider).valueOrNull ?? const [])
        m.color,
    };
    for (final c in kMemberPalette) {
      if (!used.contains(c)) return c;
    }
    return kMemberPalette.first;
  }

  bool get _nameValid => _nameCtrl.text.trim().isNotEmpty && !_duplicate;

  /// 名称唯一性在本地判断：成员名单是一次性全量加载的几百字节，
  /// 不必为每次键盘输入发一次 SQL 查询。
  void _recheckName() {
    final name = _nameCtrl.text.trim();
    final others = ref.read(allMembersProvider).valueOrNull ?? const <Member>[];
    final duplicate = name.isNotEmpty &&
        others.any((m) => m.name == name && m.id != widget.member?.id);
    if (duplicate != _duplicate) {
      setState(() => _duplicate = duplicate);
    } else {
      setState(() {});
    }
  }

  void _save() {
    if (!_nameValid || _saving) return;
    setState(() => _saving = true);
    Navigator.pop(context,
        MemberEditResult(name: _nameCtrl.text.trim(), color: _color));
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = BeeTokens.textSecondary(context);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('member-edit-name'),
              controller: _nameCtrl,
              autofocus: widget.focusName,
              textInputAction: TextInputAction.done,
              maxLength: 12,
              onChanged: (_) => _recheckName(),
              onSubmitted: (_) => _save(),
              decoration: InputDecoration(
                hintText: l.memberNameHint,
                counterText: '',
                filled: true,
                fillColor: BeeTokens.surfaceSecondary(context),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                errorText: _duplicate ? l.memberNameDuplicate : null,
              ),
            ),
            const SizedBox(height: 18),
            Text(l.memberColor,
                style: TextStyle(fontSize: 12, color: muted)),
            const SizedBox(height: 10),
            Wrap(
              spacing: 14,
              runSpacing: 14,
              children: [
                for (final color in kMemberPalette)
                  GestureDetector(
                    key: ValueKey('member-color-$color'),
                    onTap: () => setState(() => _color = color),
                    child: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: Color(color),
                        shape: BoxShape.circle,
                        border: _color == color
                            ? Border.all(color: theme.colorScheme.onSurface, width: 2)
                            : null,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 24),
            BeeButton(
              label: l.commonSave,
              onPressed: _nameValid && !_saving ? _save : null,
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}
