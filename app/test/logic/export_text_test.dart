// 匯出時文字的時間換算（`docs/archive/04-text.md` 小項 3「時間對不對」）。
import 'dart:math';

import 'package:app/logic/clip.dart';
import 'package:app/logic/export_command.dart';
import 'package:app/logic/export_text.dart';
import 'package:app/logic/sequence.dart';
import 'package:app/logic/text_item.dart';
import 'package:app/logic/text_visibility.dart';
import 'package:app/logic/timeline_data.dart';
import 'package:app/logic/timestamp.dart';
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

  group('時間戳換成輸出格（跟文字同一套規則）', () {
    TimestampCue cue(int clipIndex, int start, int end, {String label = 'L'}) =>
        TimestampCue(
          clip: clipIndex,
          start: start,
          end: end,
          status: StampStatus.shown,
          label: label,
        );

    List<(int, int)> stampsOf(List<Clip> clips, List<TimestampCue> cues) => [
      for (final c in exportStampCues(clips, cues)) (c.start, c.end),
    ];

    test('偶數格、奇數格跟文字一樣換算', () {
      final clips = [clip(0, 600)];
      expect(stampsOf(clips, [cue(0, 60, 240)]), [(30, 120)]);
      expect(stampsOf(clips, [cue(0, 61, 241)]), [(31, 121)]);
    });

    test('整段的時間戳：從 0 到輸出總格數', () {
      final clips = [clip(0, 600), clip(0, 301)];
      final cues = [cue(0, 0, 600), cue(1, 600, 901)];
      final counts = exportFrameCounts(clips);
      expect(stampsOf(clips, cues), [
        (0, counts[0]),
        (counts[0], counts[0] + counts[1]),
      ]);
    });

    test('對齊接縫：新的一段第一格就換成新的時間（兩段各 301 格）', () {
      final clips = [clip(0, 301), clip(0, 301)];
      final firstCount = exportFrameCounts(clips).first;
      final out = exportStampCues(clips, [cue(0, 0, 301), cue(1, 301, 602)]);
      expect(out[0].end, firstCount);
      expect(out[1].start, firstCount);
    });

    test('很短的段被補成 1 格、整條往後挪：後面的時間戳仍跟那段第一格同一格', () {
      final clips = [clip(0, 1), clip(0, 1), clip(0, 600)];
      expect(exportFrameCounts(clips), [1, 1, 299]);
      final out = exportStampCues(clips, [cue(2, 2, 602)]);
      expect(out.single.start, 2);
      expect(out.single.end, 301);
    });

    test('最後一段一直顯示到片尾', () {
      final clips = [clip(0, 600), clip(0, 123)];
      final total = exportFrameCounts(clips).fold(0, (a, b) => a + b);
      final out = exportStampCues(clips, [cue(1, 600, 723)]);
      expect(out.single.end, total);
    });

    test('合併過的（跨好幾段）：從第一段開始到最後一段結束', () {
      final clips = [clip(0, 300), clip(300, 600), clip(0, 120)];
      final merged = mergeCues([
        cue(0, 0, 300),
        cue(1, 300, 600),
        cue(2, 600, 720),
      ]);
      expect(merged.length, 1);
      expect(stampsOf(clips, merged), [(0, 360)]);
    });

    test('出錯的、整個在片尾之後的、換成輸出格不到 1 格的：不放進去', () {
      final clips = [clip(0, 600)];
      final bad = TimestampCue(
        clip: 0,
        start: 0,
        end: 600,
        status: StampStatus.error,
        label: '!',
        error: '壞',
      );
      expect(exportStampCues(clips, [bad]), isEmpty);
      expect(exportStampCues(clips, [cue(0, 600, 700)]), isEmpty);
      expect(exportStampCues(clips, [cue(0, 599, 600)]), isEmpty);
    });

    test('指到不存在的段：丟錯（存檔被改壞），不略過', () {
      final clips = [clip(0, 600)];
      expect(
        () => exportStampCues(clips, [cue(3, 0, 100)]),
        throwsA(isA<TextException>()),
      );
    });

    test('隨機時間軸：每段的時間戳換出來的輸出格，跟「剛好蓋住那段的文字」一模一樣', () {
      final random = Random(7);
      for (var round = 0; round < 200; round++) {
        final count = 1 + random.nextInt(6);
        final clips = [
          for (var i = 0; i < count; i++)
            clip(
              random.nextInt(100),
              100 + random.nextInt(800),
              speed: 50 + random.nextInt(151),
            ),
        ];
        final seq = Sequence(clips);
        final cues = [
          for (var i = 0; i < clips.length; i++)
            cue(i, seq.startOf(i), seq.startOf(i) + clipFrames(clips[i])),
        ];
        final texts = [
          for (var i = 0; i < clips.length; i++)
            TextItem(
              text: 't$i',
              clip: i,
              from: clips[i].start * 100,
              to: clips[i].end * 100,
              track: i,
            ),
        ];
        final fromText = {
          for (final c in exportTextCues(clips, texts))
            texts[c.index].clip: (c.start, c.end),
        };
        final fromStamp = {
          for (final c in exportStampCues(clips, cues))
            c.clip: (c.start, c.end),
        };
        expect(fromStamp, fromText, reason: '第 $round 輪 $clips');
      }
    });

    test('跟預覽逐格比：預覽顯示哪段的時間戳，匯出同一格就是同一段', () {
      final random = Random(11);
      for (var round = 0; round < 50; round++) {
        final clips = [
          for (var i = 0; i < 4; i++)
            clip(0, 100 + random.nextInt(500), speed: 50 + random.nextInt(151)),
        ];
        final seq = Sequence(clips);
        final cues = [
          for (var i = 0; i < clips.length; i++)
            cue(i, seq.startOf(i), seq.startOf(i) + clipFrames(clips[i])),
        ];
        final out = exportStampCues(clips, cues);
        final counts = exportFrameCounts(clips);
        final total = counts.fold(0, (a, b) => a + b);
        for (var n = 0; n < total; n++) {
          // 輸出第 n 格對應的預覽格：第 2n 格（30fps → 60fps）
          final preview = (2 * n).clamp(0, seq.totalFrames - 1);
          final previewClip = seq.locate(preview).index;
          final exported = out.where((c) => n >= c.start && n < c.end);
          // 整條時間軸每一格都該有一個時間戳，而且是同一段（短段被補格的接縫除外，差 1 格內）
          expect(exported.length, 1, reason: '輸出第 $n 格');
          final got = exported.single.clip;
          if ((got - previewClip).abs() > 0) {
            // 只允許在接縫上差一段
            expect((got - previewClip).abs(), 1, reason: '輸出第 $n 格');
          }
        }
      }
    });
  });
}
