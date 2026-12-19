import 'package:app/media/probe_output.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('只留 ffprobe 結果那一級（STDERR），一般資訊、警告都不要', () {
    final text = ffprobeOutputFromLogs([
      (level: 32, message: 'Input #0, mov,mp4, from \'x.mp4\':\n'),
      (level: ffprobeOutputLevel, message: '{\n'),
      (level: 24, message: 'some warning\n'),
      (level: ffprobeOutputLevel, message: '  "streams": []\n}\n'),
    ]);
    expect(text, '{\n  "streams": []\n}\n');
  });

  test('沒有任何結果那一級的紀錄 → 空字串（呼叫的人要當成失敗）', () {
    expect(
      ffprobeOutputFromLogs([(level: 32, message: 'Input #0, mov\n')]),
      '',
    );
    expect(ffprobeOutputFromLogs(const []), '');
  });

  test('等級數字是套件的 STDERR（-16）', () {
    expect(ffprobeOutputLevel, -16);
  });
}
