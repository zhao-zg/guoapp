class AppUpdateDownloadStatus {
  const AppUpdateDownloadStatus({
    this.status = 'idle',
    this.received = 0,
    this.total = 0,
    this.path = '',
    this.error = '',
  });

  factory AppUpdateDownloadStatus.fromMap(Map<String, dynamic> data) =>
      AppUpdateDownloadStatus(
        status: data['status'] as String? ?? 'idle',
        received: (data['received'] as num?)?.toInt() ?? 0,
        total: (data['total'] as num?)?.toInt() ?? 0,
        path: data['path'] as String? ?? '',
        error: data['error'] as String? ?? '',
      );

  final String status;
  final int received;
  final int total;
  final String path;
  final String error;

  bool get done => status == 'done';
  bool get failed => status == 'error';
  double? get fraction =>
      total <= 0 ? null : (received / total).clamp(0.0, 1.0);
}
