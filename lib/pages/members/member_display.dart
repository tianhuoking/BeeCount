import 'package:flutter/material.dart';

import '../../data/db.dart';

/// 成员可选显示色：固定 8 色。与分类/标签色板一样不给全色谱，
/// 保证任意家庭规模下成员色点仍能互相区分。
const List<int> kMemberPalette = [
  0xFF7FD1C1,
  0xFFF2A65A,
  0xFF8AA8F2,
  0xFFE48AA8,
  0xFFB08BE0,
  0xFFE5C453,
  0xFF7FB77E,
  0xFF9AA0A6,
];

/// 成员色点的实际颜色。
///
/// 历史预设成员 `color` 为 NULL，这里按 id 稳定派生一个色板色：
/// - 同一条成员在列表、选择器、统计页永远同色；
/// - 不随 `sortOrder` 或拖拽顺序变化；
/// - 用户一旦在管理页选过颜色，就用库里的值。
Color memberDotColor(Member member, {required Color fallback}) {
  final fixed = member.color;
  if (fixed != null) return Color(fixed);
  if (member.id <= 0) return fallback;
  return Color(kMemberPalette[(member.id - 1) % kMemberPalette.length]);
}

/// 「家庭公共」没有专门字段，按约定名识别（改名后不再显示公共标签）。
bool isPublicMember(Member? member) => member?.name == '家庭公共';

