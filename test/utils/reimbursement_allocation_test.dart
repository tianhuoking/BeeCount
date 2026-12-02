import 'package:beecount/utils/reimbursement_allocation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('allocateByAmount 正常分摊', () {
    test('单笔等价于全额', () {
      expect(allocateByAmount([320], 320), [320.0]);
    });

    test('能整除时按比例均分', () {
      expect(allocateByAmount([100, 100, 100], 150), [50.0, 50.0, 50.0]);
    });

    test('除不尽时尾差按余数补齐，合计精确', () {
      final result = allocateByAmount([100, 100, 100], 100);
      expect(result.reduce((a, b) => a + b), closeTo(100, 1e-9));
      expect(result.first, closeTo(33.34, 1e-9));
      expect(result[1], closeTo(33.33, 1e-9));
      expect(result[2], closeTo(33.33, 1e-9));
    });

    test('任何一笔都不超出自身原额（0.99 分三笔的经典坑）', () {
      final bases = [0.34, 0.33, 0.33];
      final result = allocateByAmount(bases, 0.99);
      for (var i = 0; i < bases.length; i++) {
        expect(result[i], lessThanOrEqualTo(bases[i] + 1e-9));
      }
      expect(result.reduce((a, b) => a + b), closeTo(0.99, 1e-9));
    });

    test('真实两笔按原额比例分摊', () {
      final result = allocateByAmount([320, 460], 700);
      expect(result[0], closeTo(287.18, 1e-9));
      expect(result[1], closeTo(412.82, 1e-9));
      expect(result.reduce((a, b) => a + b), closeTo(700, 1e-9));
    });

    test('到账额等于原额合计时逐笔全额', () {
      expect(allocateByAmount([320, 460, 68.5], 848.5), [320.0, 460.0, 68.5]);
    });

    test('原额为 0 的笔分到 0', () {
      expect(allocateByAmount([0, 100], 100), [0.0, 100.0]);
    });

    test('总到账 0.01 只落在一笔上', () {
      final result = allocateByAmount([10, 10, 10], 0.01);
      expect(result.reduce((a, b) => a + b), closeTo(0.01, 1e-9));
      expect(result.where((v) => v > 0).length, 1);
    });
  });

  group('allocateByAmount 非法输入', () {
    test('到账额超过原额合计', () {
      expect(() => allocateByAmount([100, 100], 250), throwsArgumentError);
    });

    test('到账额不大于 0', () {
      expect(() => allocateByAmount([100], 0), throwsArgumentError);
      expect(() => allocateByAmount([100], -5), throwsArgumentError);
    });

    test('原额列表为空', () {
      expect(() => allocateByAmount(const [], 10), throwsArgumentError);
    });

    test('含负数原额', () {
      expect(() => allocateByAmount([-1, 100], 50), throwsArgumentError);
    });

    test('原额合计为 0', () {
      expect(() => allocateByAmount([0, 0], 1), throwsArgumentError);
    });
  });
}
