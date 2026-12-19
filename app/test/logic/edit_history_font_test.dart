// 刪字型時，復原紀錄的每一步都要換掉，不然按復原會拿回指到已刪字型的文字。
import 'package:app/logic/clip.dart';
import 'package:app/logic/edit_history.dart';
import 'package:app/logic/text_font.dart';
import 'package:app/logic/text_item.dart';
import 'package:app/logic/timeline_data.dart';
import 'package:flutter_test/flutter_test.dart';

const gone = 'u_0123abcd';
const kept = 'u_ffff';

TimelineData withText(String text, String font) =>
    const TimelineData(clips: [Clip(file: 'a.mp4', start: 0, end: 1200)])
        .addText(
          0,
          text: text,
          look: TextLook(font: font),
        );

Set<String> fontsIn(TimelineData d) => {for (final t in d.texts) t.look.font};

void main() {
  test('復原、重做紀錄的每一步都換掉，按復原也拿不回已刪的字型', () {
    final h = EditHistory();
    final s0 = withText('甲', gone);
    final s1 = s0.addText(
      100,
      text: '乙',
      look: const TextLook(font: kept),
    );
    final s2 = s1.addText(
      200,
      text: '丙',
      look: const TextLook(font: gone),
    );
    h.record(s0, s1);
    h.record(s1, s2);
    // 復原一步：s2 進重做、s1 是現在
    expect(h.undoTarget, s1);
    h.undone(s2);

    h.mapAll((d) => replaceFontInTimeline(d, gone));

    expect(fontsIn(h.undoTarget!), isNot(contains(gone)));
    expect(fontsIn(h.redoTarget!), isNot(contains(gone)));
    // 其他字型沒動
    expect(fontsIn(h.redoTarget!), contains(kept));
    expect(h.redoTarget!.texts.map((t) => t.text), ['甲', '乙', '丙']);
  });

  test('步數不變、沒用到的紀錄原封不動', () {
    final h = EditHistory();
    final s0 = withText('甲', kept);
    final s1 = s0.addText(100, text: '乙');
    h.record(s0, s1);
    h.mapAll((d) => replaceFontInTimeline(d, gone));
    expect(identical(h.undoTarget, s0), isTrue);
    h.undone(s1);
    expect(h.undoTarget, isNull);
  });
}
