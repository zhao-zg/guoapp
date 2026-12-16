import 'package:buliao_app/core/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('直播章节解析出 live，普通章节不受影响', () {
    final live = DramaDetail.fromJson({
      'drama': {
        'id': 'zhibo:live_1',
        'source': 'zhibo',
        'title': 'CCTV-1',
        'episodes': 1,
      },
      'chapters': [
        {
          'id': 'zhibo:live_1:L0E0',
          'title': '直播 · 3 条线路',
          'videoUrl': 'http://example.com/live.m3u8',
          'currentEpisode': 1,
          'mediaType': 'live',
        },
      ],
    });
    expect(live.live, isTrue);
    expect(live.episodes.first.live, isTrue);

    final vod = DramaDetail.fromJson({
      'drama': {'id': 'x:1', 'source': 'hongguo', 'title': '短剧', 'episodes': 2},
      'chapters': [
        {
          'id': 'x:1:1',
          'title': '第1集',
          'videoUrl': 'http://example.com/1.m3u8',
          'currentEpisode': 1,
        },
        {
          'id': 'x:1:2',
          'title': '第2集',
          'videoUrl': 'http://example.com/2.m3u8',
          'currentEpisode': 2,
        },
      ],
    });
    expect(vod.live, isFalse);
    expect(vod.episodes.every((episode) => !episode.live), isTrue);
  });
}
