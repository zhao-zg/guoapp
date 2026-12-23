import 'package:buliao_app/features/update/app_update.dart';
import 'package:buliao_app/features/update/app_update_download.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('拆分架构 APK 的版本号还原为构建号', () {
    expect(baseBuildNumber('101'), 101);
    expect(baseBuildNumber('2101'), 101);
    expect(baseBuildNumber('4101'), 101);
    expect(baseBuildNumber(''), 0);
  });

  test('展示版本号按需附加构建通道', () {
    expect(formatDisplayVersion('2.0.7', channel: ''), '2.0.7');
    expect(
      formatDisplayVersion(
        '2.0.7',
        channel: 'pre-release · 20261203 · 70c0876',
      ),
      '2.0.7 (pre-release · 20261203 · 70c0876)',
    );
    expect(formatDisplayVersion('', channel: 'pre-release'), '');
  });

  test('应用更新下载状态解析进度', () {
    final downloading = AppUpdateDownloadStatus.fromMap({
      'status': 'downloading',
      'received': 25,
      'total': 100,
    });
    expect(downloading.done, isFalse);
    expect(downloading.failed, isFalse);
    expect(downloading.fraction, 0.25);

    final done = AppUpdateDownloadStatus.fromMap({
      'status': 'done',
      'path': '/tmp/update.exe',
    });
    expect(done.done, isTrue);
    expect(done.path, '/tmp/update.exe');
    expect(done.fraction, isNull);

    final failed = AppUpdateDownloadStatus.fromMap({
      'status': 'error',
      'error': '下载失败',
    });
    expect(failed.failed, isTrue);
    expect(failed.error, '下载失败');
  });
}
