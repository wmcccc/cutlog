// 匯出時字型不見：擋下，不能默默用思源黑體匯出（`specs/product.md`「文字」）。
import 'dart:io';

import 'package:app/logic/text_item.dart';
import 'package:app/logic/timestamp.dart';
import 'package:flutter_test/flutter_test.dart';

import 'exporter_test.dart' show Harness, expectExportError, harnesses;
import 'exporter_text_test.dart' show item;

const lost = 'u_dead';
const fine = 'u_0aaa';

String? problemOf(String font) =>
    font == lost ? '原檔讀不到：FileNotFoundException boom' : null;

TimestampCue stamp(int start, int end) => TimestampCue(
  clip: 0,
  start: start,
  end: end,
  status: StampStatus.shown,
  label: '2026.12.20 09:41',
);

void main() {
  tearDown(() {
    for (final h in harnesses) {
      if (h.root.existsSync()) h.root.deleteSync(recursive: true);
    }
    harnesses.clear();
  });

  test('文字用了不見的字型：列出是哪幾句和完整原因，不畫圖、不跑 FFmpeg', () async {
    final h = Harness(fontProblem: problemOf);
    await expectExportError(
      h.export(
        texts: [
          item('甲', 0, 60, look: const TextLook(font: lost)),
          item('乙', 30, 60, look: const TextLook(font: fine)),
          item('丙', 60, 60, look: const TextLook(font: lost)),
        ],
      ),
      ['第 1 句', '甲', '第 3 句', '丙', 'FileNotFoundException boom', lost],
    );
    expect(h.written, isEmpty);
    expect(h.runner.ffmpegCalls, isEmpty);
    expect(Directory('${h.base}/text-tmp').existsSync(), isFalse);
    expect(File(h.finalPath).existsSync(), isFalse);
  });

  test('訊息裡不會出現沒問題的那句', () async {
    final h = Harness(fontProblem: problemOf);
    try {
      await h.export(
        texts: [
          item('甲', 0, 60, look: const TextLook(font: lost)),
          item('乙乙乙', 30, 60, look: const TextLook(font: fine)),
        ],
      );
      fail('應該丟錯');
    } catch (e) {
      expect('$e', isNot(contains('乙乙乙')));
    }
  });

  test('時間戳用了不見的字型：訊息寫「時間戳」', () async {
    final h = Harness(fontProblem: problemOf);
    await expectExportError(
      h.export(
        stamps: [stamp(0, 60)],
        stampLook: defaultTimestampLook.copyWith(font: lost),
      ),
      ['時間戳', 'boom'],
    );
    expect(h.runner.ffmpegCalls, isEmpty);
  });

  test('整張在畫面外、不會畫的文字也一樣擋（字型不見就是不見）', () async {
    final h = Harness(fontProblem: problemOf);
    await expectExportError(
      h.export(
        texts: [
          item('畫面外', 0, 60, look: const TextLook(font: lost, x: 2, y: 2)),
        ],
      ),
      ['畫面外', 'boom'],
    );
  });

  test('字型都正常：照常匯出', () async {
    final h = Harness(fontProblem: problemOf);
    await h.export(
      texts: [item('甲', 0, 60, look: const TextLook(font: fine))],
    );
    expect(h.written, hasLength(1));
    expect(File(h.finalPath).existsSync(), isTrue);
  });

  test('時間戳關掉（沒有時間戳）時，時間戳樣式用了不見的字型不擋', () async {
    final h = Harness(fontProblem: problemOf);
    await h.export(stampLook: defaultTimestampLook.copyWith(font: lost));
    expect(File(h.finalPath).existsSync(), isTrue);
  });
}
