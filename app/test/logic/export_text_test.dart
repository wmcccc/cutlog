// 匯出時文字的時間換算（`specs/04-text.md` 小項 3「時間對不對」）。
import 'dart:math';

import 'package:app/logic/clip.dart';
import 'package:app/logic/export_command.dart';
import 'package:app/logic/export_text.dart';
import 'package:app/logic/text_item.dart';
import 'package:app/logic/text_visibility.dart';
import 'package:app/logic/timeline_data.dart';
import 'package:flutter_test/flutter_test.dart';

Clip clip(int start, int end, {int speed = 100}) =>
    Clip(file: '/a.mp4', start: start, end: end, speed: speed);

/// 直接指定時間軸格數的文字（一段 [clip] 裡，從那段的第 [offset] 格開始，長 [length] 格）。
TextItem textAt(
  List<Clip> clips,
  int index,
  int offset,
  int length, {
  String text = 't',
  int track = 0,
}) {
  final c = clips[index];
  final from = c.start * 100 + offset * c.speed;
  return TextItem(
    text: text,
    clip: index,
    from: from,
    to: from + length * c.speed,
    track: track,
  );
}

List<(int, int)> cuesOf(List<Clip> clips, List<TextItem> texts) => [
  for (final c in exportTextCues(clips, texts)) (c.start, c.end),
];

void main() {
  group('開始、結束換成輸出格（30fps）', () {
    final clips = [clip(0, 600)]; // 600 格＝10 秒＝輸出 300 格

    test('偶數格：60～240 → 30～120', () {
      expect(cuesOf(clips, [textAt(clips, 0, 60, 180)]), [(30, 120)]);
    });

    test('奇數格：61～241 → 31～121（開始往後進位，跟預覽「第 2n 格」同一格）', () {
      expect(cuesOf(clips, [textAt(clips, 0, 61, 180)]), [(31, 121)]);
    });

    test('第 0 格開始', () {
      expect(cuesOf(clips, [textAt(clips, 0, 0, 180)]), [(0, 90)]);
    });

    test('到片尾：540～600 → 270～300', () {
      expect(cuesOf(clips, [textAt(clips, 0, 540, 60)]), [(270, 300)]);
    });

    test('結束那格不顯示：前一句結束＝後一句開始，輸出格不重疊', () {
      final texts = [textAt(clips, 0, 0, 181), textAt(clips, 0, 181, 180)];
      final cues = exportTextCues(clips, texts);
      expect(cues[0].end, cues[1].start);
    });
  });

  group('超過片尾、太短的文字', () {
    final clips = [clip(0, 600)];

    test('跨過片尾：切到片尾（輸出 300 格）', () {
      expect(cuesOf(clips, [textAt(clips, 0, 550, 150)]), [(275, 300)]);
    });

    test('整句在片尾之後：不放進去', () {
      expect(exportTextCues(clips, [textAt(clips, 0, 600, 100)]), isEmpty);
    });

    test('切完不到 1 個輸出格：不放進去（不會有 0 格的文字）', () {
      // 599～600 只有 1 個 60fps 格，換成輸出格是 300～300
      expect(exportTextCues(clips, [textAt(clips, 0, 599, 100)]), isEmpty);
      expect(exportTextCues(clips, [textAt(clips, 0, 101, 1)]), isEmpty);
    });

    test('每一句留下來的都是開始 < 結束', () {
      final texts = [for (var i = 0; i < 600; i += 7) textAt(clips, 0, i, 6)];
      for (final c in exportTextCues(clips, texts)) {
        expect(c.end, greaterThan(c.start));
      }
    });
  });

  group('跟片段接縫', () {
    test('對齊接縫的文字，跟那段第一格同一格出現（兩段各 301 格）', () {
      final clips = [clip(0, 301), clip(0, 301)];
      final firstCount = exportFrameCounts(clips).first; // 151
      final text = textAt(clips, 1, 0, 100);
      expect(exportTextCues(clips, [text]).single.start, firstCount);
    });

    test('很短的段（匯出時被補成 1 格）後面，接縫上的文字仍跟那段第一格同一格', () {
      // 第 2 段只有 1 格，算出來是 0 格、被補成 1 格，後面每段都往後挪 1 格
      final clips = [clip(0, 1), clip(0, 1), clip(0, 600)];
      expect(exportFrameCounts(clips), [1, 1, 299]);
      final startOfThird = 2; // 前兩段各 1 格
      expect(
        exportTextCues(clips, [textAt(clips, 2, 0, 180)]).single.start,
        startOfThird,
      );
      // 在第二段（只有一格）的文字：跟那一格同一格
      expect(
        exportTextCues(clips, [textAt(clips, 1, 0, 1)]).single,
        isA<ExportTextCue>()
            .having((c) => c.start, 'start', 1)
            .having((c) => c.end, 'end', 2),
      );
    });

    test('改過速度的段後面的文字，時間照時間軸算', () {
      // 第 1 段 600 格；第 2 段原片 600 格、2 倍速＝時間軸 300 格
      final clips = [clip(0, 600), clip(0, 600, speed: 200)];
      final data = TimelineData(
        clips: clips,
        texts: [textAt(clips, 1, 50, 180)],
      );
      final span = data.spanOf(data.texts.single);
      expect((span.start, span.end), (650, 830));
      expect(cuesOf(clips, data.texts), [(325, 415)]);
    });
  });

  group('疊放順序', () {
    test('軌道小的先畫，下面那條軌（軌道大）畫在後面', () {
      final clips = [clip(0, 600)];
      final texts = [
        textAt(clips, 0, 0, 100, text: 'c', track: 2),
        textAt(clips, 0, 0, 100, text: 'a', track: 0),
        textAt(clips, 0, 0, 100, text: 'b', track: 1),
      ];
      expect(
        [for (final c in exportTextCues(clips, texts)) c.index],
        [1, 2, 0],
      );
    });
  });

  group('壞資料', () {
    test('指到不存在的段：丟 TextException，訊息說第幾句', () {
      final clips = [clip(0, 600)];
      final bad = TextItem(text: 'x', clip: 5, from: 0, to: 600);
      expect(
        () => exportTextCues(clips, [bad]),
        throwsA(
          isA<TextException>().having(
            (e) => e.message,
            'message',
            allOf(contains('第 1 句'), contains('第 6 段')),
          ),
        ),
      );
    });
  });

  test('跟預覽逐格一樣：隨機時間軸，輸出每一格顯示的文字和順序 = 預覽在第 2n 格', () {
    final random = Random(20261218);
    for (var trial = 0; trial < 300; trial++) {
      final clips = [
        for (var i = 0, n = 1 + random.nextInt(5); i < n; i++)
          () {
            final speed = [50, 100, 150, 200][random.nextInt(4)];
            // 原片至少 4 格：2 倍速時時間軸還有 2 格，匯出不會被補格
            return clip(0, 4 + random.nextInt(300), speed: speed);
          }(),
      ];
      final texts = [
        for (var i = 0, n = random.nextInt(8); i < n; i++)
          textAt(
            clips,
            random.nextInt(clips.length),
            random.nextInt(clipFrames(clips[0]).clamp(1, 1 << 30)),
            6 + random.nextInt(400),
            text: 't$i',
            track: random.nextInt(3),
          ),
      ];
      final data = TimelineData(clips: clips, texts: texts);
      final cues = exportTextCues(clips, texts);
      final outFrames = exportFrameCounts(clips).fold(0, (a, b) => a + b);
      for (final c in cues) {
        expect(c.end, greaterThan(c.start), reason: 'trial $trial');
        expect(c.end, lessThanOrEqualTo(outFrames), reason: 'trial $trial');
      }
      for (var n = 0; n < outFrames; n++) {
        final fromExport = [
          for (final c in cues)
            if (n >= c.start && n < c.end) c.index,
        ];
        expect(
          fromExport,
          textsShownAt(data, 2 * n),
          reason: 'trial $trial，輸出第 $n 格',
        );
      }
    }
  });
}
