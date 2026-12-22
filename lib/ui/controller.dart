// 转换队列的模型与控制器（ChangeNotifier，不依赖任何 UI）。

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../ncm/ncm_decrypt.dart';
import '../src/platform.dart';
import '../src/source.dart';

export '../src/source.dart';

enum JobStatus { queued, working, done, error }

class ConvertJob {
  ConvertJob({required this.id, required this.name, required this.source});

  final String id;
  final String name;
  final PickedSource source;

  JobStatus status = JobStatus.queued;
  NcmResult? result;
  String? error;

  /// web 上试听用的 blob URL；原生平台为 null（用字节源播放）。
  String? playableUrl;
  bool isPlaying = false;

  void releasePlayback() {
    final url = playableUrl;
    if (url != null) {
      playableUrl = null;
      releasePlayableUrl(url);
    }
  }
}

class ConversionController extends ChangeNotifier {
  final List<ConvertJob> jobs = [];
  int _seq = 0;
  bool _working = false;
  bool _disposed = false;

  /// 是否尝试从网易云 CDN 拉取封面（联网，失败静默跳过）。
  bool fetchCover = true;

  int get doneCount => jobs.where((j) => j.status == JobStatus.done).length;
  bool get isWorking => _working;

  ConvertJob enqueue(PickedSource source) {
    final job = ConvertJob(id: 'j${_seq++}', name: source.name, source: source);
    jobs.add(job);
    notifyListeners();
    unawaited(_pump());
    return job;
  }

  void removeJob(ConvertJob job) {
    job.releasePlayback();
    jobs.remove(job);
    notifyListeners();
  }

  void clear() {
    for (final j in jobs) {
      j.releasePlayback();
    }
    jobs.clear();
    notifyListeners();
  }

  void setPlaying(ConvertJob? job, bool playing) {
    for (final j in jobs) {
      if (j != job && j.isPlaying) j.isPlaying = false;
    }
    if (job != null) job.isPlaying = playing;
    notifyListeners();
  }

  Future<void> _pump() async {
    if (_working) return;
    ConvertJob? next;
    for (final j in jobs) {
      if (j.status == JobStatus.queued) {
        next = j;
        break;
      }
    }
    if (next == null) return;
    final job = next;
    _working = true;
    job.status = JobStatus.working;
    notifyListeners();
    final fetchCoverEnabled = fetchCover;
    final name = job.name;
    try {
      final bytes = await job.source.read();
      // 只把可跨 Isolate 传递的值（String / Uint8List / bool）带进闭包
      final res = await runInBackground(
        () => decryptFile(name, bytes, fetchCover: fetchCoverEnabled),
      );
      job.result = res;
      job.status = JobStatus.done;
    } catch (e) {
      job.status = JobStatus.error;
      job.error = _friendlyError(e);
    }
    _working = false;
    if (!_disposed) notifyListeners();
    unawaited(_pump());
  }

  static String _friendlyError(Object e) {
    var s = e.toString();
    if (s.startsWith('FormatException: ')) {
      s = s.substring('FormatException: '.length);
    } else if (s.startsWith('Exception: ')) {
      s = s.substring('Exception: '.length);
    }
    if (s.contains('CTENFDAM')) return '不是有效的 NCM 文件';
    return s.isEmpty ? '转换失败' : s;
  }

  @override
  void dispose() {
    _disposed = true;
    for (final j in jobs) {
      j.releasePlayback();
    }
    super.dispose();
  }
}
