// 试听播放器：包装 audioplayers，同一时间只播一首。
//
// - 原生平台：直接用字节源（audioplayers 会在 macOS/Windows 上自动落到临时文件）。
// - Web：用 blob URL 的 UrlSource 播放（BytesSource 在 web 上会转成 data URI，大文件很慢）。

import 'dart:async';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';

import '../ncm/ncm_decrypt.dart';
import '../src/platform.dart';
import 'controller.dart';

class PreviewPlayer {
  AudioPlayer? _player;
  ConvertJob? _current;
  bool _releasing = false;

  /// 播放状态变化（isPlaying / 结束）时回调。
  void Function()? onChanged;

  Future<AudioPlayer> _ensurePlayer() async {
    final existing = _player;
    if (existing != null) return existing;
    final p = AudioPlayer();
    p.onPlayerComplete.listen((_) async {
      _current?.isPlaying = false;
      onChanged?.call();
    });
    p.onPlayerStateChanged.listen((state) {
      if (state == PlayerState.completed) {
        _current?.isPlaying = false;
        onChanged?.call();
      }
    });
    _player = p;
    return p;
  }

  Future<void> playJob(ConvertJob job, NcmResult res) async {
    await stop();
    final p = await _ensurePlayer();
    _current = job;
    try {
      if (kIsWeb) {
        // web：字节 → blob URL（比 data URI 省内存）
        String? url = job.playableUrl;
        if (url == null) {
          url = await makePlayableUrl(res.data, res.mime);
          job.playableUrl = url;
        }
        if (url != null) {
          await p.play(UrlSource(url, mimeType: res.mime));
        } else {
          await p.play(BytesSource(res.data, mimeType: res.mime));
        }
      } else {
        await p.play(BytesSource(res.data, mimeType: res.mime));
      }
    } catch (e) {
      _current = null;
      rethrow;
    }
  }

  Future<void> stop() async {
    final p = _player;
    if (p == null) {
      _current?.isPlaying = false;
      _current = null;
      return;
    }
    _releasing = true;
    try {
      await p.stop();
    } catch (_) {
      // 忽略停止错误
    } finally {
      _releasing = false;
    }
    final c = _current;
    if (c != null) {
      c.isPlaying = false;
      _current = null;
    }
  }

  bool get isReleasing => _releasing;

  Future<void> dispose() async {
    _current = null;
    final p = _player;
    _player = null;
    if (p != null) {
      try {
        await p.dispose();
      } catch (_) {}
    }
  }
}
