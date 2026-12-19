// 拍攝時間：讀、換時區、算開始時間、格式（`docs/archive/04-text.md` 小項 5）。
// 錯了會顯示錯的時間，很難發現，所以時區、跨日、夏令時間、減片長都逐項測。
import 'package:app/logic/capture_time.dart';
import 'package:flutter_test/flutter_test.dart';

/// 固定的時區：台灣 +8、沒有夏令時間。
Duration taiwan(DateTime utc) => const Duration(hours: 8);

/// 有夏令時間的假時區：4～9 月（UTC）是 +2，其他月份 +1。
Duration europe(DateTime utc) =>
    Duration(hours: utc.month >= 4 && utc.month <= 9 ? 2 : 1);

String label(CaptureInfo info) => switch (info) {
  CaptureAt(:final wall) => formatCapture(wall),
  CaptureNone(:final reason) => 'none:$reason',
  CaptureError(:final message) => 'error:$message',
};

CaptureInfo video(
  String? time, {
  double seconds = 10,
  bool end = false,
  ZoneOffset zone = taiwan,
}) => videoCaptureInfo(
  creationTime: time,
  videoSeconds: seconds,
  isEndTime: end,
  zone: zone,
);

CaptureInfo photo(String? time, {String? offset, ZoneOffset zone = taiwan}) =>
    photoCaptureInfo(dateTime: time, offset: offset, zone: zone);

void main() {
  group('格式', () {
    test('補零、秒數不顯示', () {
      expect(
        formatCapture(DateTime.utc(2026, 1, 5, 7, 3, 59)),
        '2026.01.05 07:03',
      );
    });

    test('十二月、23 點、59 分', () {
      expect(
        formatCapture(DateTime.utc(2026, 12, 31, 23, 59)),
        '2026.12.31 23:59',
      );
    });

    test('午夜 00:00', () {
      expect(formatCapture(DateTime.utc(2027, 1, 1)), '2027.01.01 00:00');
    });
  });

  group('影片 creation_time（UTC → 手機時區）', () {
    test('UTC 01:41 → 台灣 09:41', () {
      expect(label(video('2026-12-20T01:41:00.000000Z')), '2026.12.20 09:41');
    });

    test('跨日：UTC 23:30 → 台灣隔天 07:30', () {
      expect(label(video('2026-12-20T23:30:00Z')), '2026.12.21 07:30');
    });

    test('跨年：UTC 12-31 23:30 → 台灣隔年 01-01 07:30', () {
      expect(label(video('2026-12-31T23:30:00Z')), '2027.01.01 07:30');
    });

    test('秒數捨去，不進位：09:41:59 → 09:41', () {
      expect(label(video('2026-12-20T01:41:59Z')), '2026.12.20 09:41');
    });

    test('沒有小數秒、有小數秒都讀得到', () {
      expect(label(video('2026-12-20T01:41:00Z')), '2026.12.20 09:41');
      expect(label(video('2026-12-20T01:41:00.5Z')), '2026.12.20 09:41');
      expect(label(video('2026-12-20T01:41:00.123456Z')), '2026.12.20 09:41');
    });

    test('沒寫時區（沒有 Z）當 UTC', () {
      expect(label(video('2026-12-20T01:41:00')), '2026.12.20 09:41');
      expect(label(video('2026-12-20 01:41:00')), '2026.12.20 09:41');
    });

    test('寫了別的時區就照它換成 UTC 再換成手機時區', () {
      // +09:00 的 10:41 ＝ UTC 01:41 ＝ 台灣 09:41
      expect(label(video('2026-12-20T10:41:00+09:00')), '2026.12.20 09:41');
    });

    test('換算用拍攝那天的時差：夏天用夏天、冬天用冬天', () {
      expect(
        label(video('2026-07-01T10:00:00Z', zone: europe)),
        '2026.07.01 12:00',
      );
      expect(
        label(video('2026-12-01T10:00:00Z', zone: europe)),
        '2026.12.01 11:00',
      );
    });

    test('預設時區用手機目前的時區（不丟錯、結果跟 toLocal 一樣）', () {
      final info = videoCaptureInfo(
        creationTime: '2026-12-20T01:41:00Z',
        videoSeconds: 5,
        isEndTime: false,
      );
      final local = DateTime.utc(2026, 12, 20, 1, 41).toLocal();
      expect(
        label(info),
        formatCapture(
          DateTime.utc(
            local.year,
            local.month,
            local.day,
            local.hour,
            local.minute,
          ),
        ),
      );
    });
  });

  group('沒有時間（不是出錯）', () {
    for (final raw in [
      null,
      '',
      '   ',
      'N/A',
      'abc',
      '2026-13-01T00:00:00Z',
      '2026-02-30T00:00:00Z',
      '2026-12-20T25:00:00Z',
      '2026-12-20',
      '1904-01-01T00:00:00Z',
      '1970-01-01T00:00:00Z',
      '1979-12-31T23:59:59Z',
      '0000-00-00T00:00:00Z',
    ]) {
      test('「$raw」 → 沒有時間，並寫出原因', () {
        final info = video(raw);
        expect(info, isA<CaptureNone>());
        expect((info as CaptureNone).reason, isNotEmpty);
      });
    }

    test('1980-01-01 當天可用', () {
      expect(
        label(video('1980-01-01T00:00:00Z', zone: (_) => Duration.zero)),
        '1980.01.01 00:00',
      );
    });

    test('未來的日期照原樣顯示', () {
      expect(label(video('2099-06-01T00:00:00Z')), '2099.06.01 08:00');
    });

    test('原因裡有原本讀到的字串，找得到問題', () {
      expect((video('abc') as CaptureNone).reason, contains('abc'));
      expect(
        (video('1970-01-01T00:00:00Z') as CaptureNone).reason,
        contains('1970'),
      );
    });
  });

  group('開始時間：相簿匯入的相機影片記的是錄完的時間，要減片長', () {
    test('手機實測：11:15:36 − 14.4 秒 → 11:15:21（UTC，再換台灣）', () {
      // 檔名 11:15:21 開始、片長 14.4 秒、creation_time 11:15:36
      final info = video(
        '2026-11-24T11:15:36Z',
        seconds: 14.4,
        end: true,
        zone: (_) => Duration.zero,
      );
      expect(label(info), '2026.11.24 11:15');
    });

    test('app 自己錄的影片：不減', () {
      expect(
        label(video('2026-12-12T13:38:03Z', seconds: 5.55)),
        '2026.12.12 21:38',
      );
    });

    test('減完剛好跨過分鐘', () {
      // 09:41:05 − 10 秒 = 09:40:55
      expect(
        label(video('2026-12-20T01:41:05Z', seconds: 10, end: true)),
        '2026.12.20 09:40',
      );
    });

    test('減完跨午夜（台灣 00:00:10 錄完、片長 30 秒 → 前一天 23:59）', () {
      expect(
        label(video('2026-12-20T16:00:10Z', seconds: 30, end: true)),
        '2026.12.20 23:59',
      );
    });

    test('減完跨年', () {
      expect(
        label(
          video(
            '2026-12-31T16:00:05Z',
            seconds: 20,
            end: true,
            zone: (_) => Duration.zero,
          ),
        ),
        '2026.12.31 15:59',
      );
      expect(
        label(
          video(
            '2027-01-01T00:00:05Z',
            seconds: 20,
            end: true,
            zone: (_) => Duration.zero,
          ),
        ),
        '2026.12.31 23:59',
      );
    });

    test('減片長之後時差用開始那一刻的（夏令時間切換當下）', () {
      // 4/1 00:00:10Z 錄完、片長 20 秒 → 開始是 3/31 23:59:50Z（3 月：+1）
      expect(
        label(
          video('2026-04-01T00:00:10Z', seconds: 20, end: true, zone: europe),
        ),
        '2026.04.01 00:59',
      );
    });

    test('減完變成 1980 年以前 → 沒有時間', () {
      expect(
        video('1980-01-01T00:00:05Z', seconds: 20, end: true),
        isA<CaptureNone>(),
      );
    });

    test('片長不能用（負數、0、非數字）→ 出錯，不當沒有時間', () {
      for (final bad in [-1.0, 0.0, double.nan, double.infinity]) {
        expect(
          video('2026-12-20T01:41:00Z', seconds: bad, end: true),
          isA<CaptureError>(),
          reason: '$bad',
        );
      }
    });

    test('不減片長時片長不影響結果', () {
      expect(
        label(video('2026-12-20T01:41:00Z', seconds: -1)),
        '2026.12.20 09:41',
      );
    });
  });

  group('照片 EXIF', () {
    test('沒有時區：照原樣顯示，不再換算', () {
      expect(label(photo('2026:12:12 18:56:20')), '2026.12.12 18:56');
    });

    test('+08:00：在台灣 → 同一個時間', () {
      expect(
        label(photo('2026:12:12 18:56:20', offset: '+08:00')),
        '2026.12.12 18:56',
      );
    });

    test('+09:00 拍的 → 台灣顯示早 1 小時', () {
      expect(
        label(photo('2026:12:12 18:56:20', offset: '+09:00')),
        '2026.12.12 17:56',
      );
    });

    test('−05:00 拍的 → 台灣晚 13 小時，會跨日', () {
      expect(
        label(photo('2026:12:12 20:00:00', offset: '-05:00')),
        '2026.12.13 09:00',
      );
    });

    test('有小數秒、秒數捨去', () {
      expect(label(photo('2026:12:12 18:56:59.923')), '2026.12.12 18:56');
    });

    test('Z 結尾的時區', () {
      expect(
        label(photo('2026:12:12 10:00:00', offset: 'Z')),
        '2026.12.12 18:00',
      );
    });

    test('時區寫壞了 → 沒有時間（記下原因），不亂猜', () {
      final info = photo('2026:12:12 10:00:00', offset: '+8');
      expect(info, isA<CaptureNone>());
      expect((info as CaptureNone).reason, contains('+8'));
    });

    for (final raw in [
      null,
      '',
      '  ',
      '0000:00:00 00:00:00',
      '    :  :     :  :  ',
      '2026-12-12 10:00:00',
      '2026:13:12 10:00:00',
      '2026:12:12 25:00:00',
      '1970:01:01 00:00:00',
      'abc',
    ]) {
      test('「$raw」 → 沒有時間', () {
        final info = photo(raw);
        expect(info, isA<CaptureNone>());
        expect((info as CaptureNone).reason, isNotEmpty);
      });
    }
  });
}
