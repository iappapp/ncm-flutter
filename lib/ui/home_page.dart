// 主页面 —— macOS 审美的 NCM 解封台。
//
// 布局：
//   ┌────────────────────────────────────────────┐
//   │  标题 + 副标题（左对齐，大标题）              │
//   │  ┌──────── 投放 / 选择卡片（虚线感）────────┐  │
//   │  └────────────────────────────────────────┘  │
//   │  结果列表：每行 = 封面圆盘 | 标题/歌手/标签   │
//   │                     | 试听 ▸ 下载 ⤓ 移除 ✕   │
//   │  底部工具条：已解出 n/m  下载全部  ZIP  清空  │
//   └────────────────────────────────────────────┘

import 'dart:async';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show Tooltip;

import '../ncm/ncm_decrypt.dart';
import '../src/drop.dart';
import '../src/platform.dart';
import 'controller.dart';
import 'player.dart';
import 'theme.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _controller = ConversionController();
  final _player = PreviewPlayer();
  bool _dragOver = false;
  bool _zipping = false;
  String? _notice;
  Timer? _noticeTimer;

  @override
  void initState() {
    super.initState();
    _player.onChanged = () {
      if (mounted) setState(() {});
    };
  }

  @override
  void dispose() {
    _noticeTimer?.cancel();
    _player.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _showNotice(String message) {
    _noticeTimer?.cancel();
    setState(() => _notice = message);
    _noticeTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _notice = null);
    });
  }

  /* ---------------- 文件输入 ---------------- */

  Future<void> _pickFiles() async {
    List<XFile> files;
    try {
      files = await openFiles(
        acceptedTypeGroups: const [
          XTypeGroup(label: 'NCM 文件', extensions: ['ncm']),
        ],
        confirmButtonText: '打开',
      );
    } catch (e) {
      _showNotice('无法打开文件选择器：$e');
      return;
    }
    _enqueueXFiles(files);
  }

  void _enqueueXFiles(List<XFile> files) {
    final accepted = files.where((f) => _isNcm(f.name)).toList();
    if (accepted.isEmpty) {
      if (files.isNotEmpty) _showNotice('只支持 .ncm 文件');
      return;
    }
    if (files.length > accepted.length) {
      _showNotice('已忽略 ${files.length - accepted.length} 个非 .ncm 文件');
    }
    for (final f in accepted) {
      // XFile.readAsBytes 在桌面读磁盘、在 web 读 blob，统一走这一条路
      _controller.enqueue(PickedSource(
        name: f.name,
        reader: f.readAsBytes,
      ));
    }
  }

  bool _isNcm(String name) => name.toLowerCase().endsWith('.ncm');

  void _onDropFiles(List<DroppedFile> files) {
    final accepted = files.where((i) => _isNcm(i.name)).toList();
    if (accepted.isEmpty) {
      _showNotice('只支持 .ncm 文件');
      return;
    }
    final ignored = files.length - accepted.length;
    for (final f in accepted) {
      // 拖放文件带延迟读取器（macOS 沙盒下在安全书签内读取）
      _controller.enqueue(PickedSource(
        name: f.name,
        reader: f.read,
      ));
    }
    _showNotice(ignored > 0 ? '已添加 ${accepted.length} 个文件，忽略 $ignored 个非 .ncm 文件' : '已添加 ${accepted.length} 个文件');
  }

  /* ---------------- 导出 ---------------- */

  Future<void> _downloadJob(ConvertJob job) async {
    final res = job.result;
    if (res == null) return;
    try {
      await saveBytes(
        suggestedName: res.fileName,
        bytes: res.data,
        typeLabel: res.ext.toUpperCase(),
        extensions: [res.ext],
        mime: res.mime,
      );
    } catch (e) {
      _showNotice('保存失败：$e');
    }
  }

  Future<void> _downloadAll() async {
    final done = _controller.jobs
        .where((j) => j.status == JobStatus.done && j.result != null)
        .toList();
    if (done.isEmpty) return;
    final used = <String>{};
    final files = <String, Uint8List>{};
    for (final j in done) {
      final r = j.result!;
      files[_uniqueName(r.fileName, used)] = r.data;
    }
    try {
      final n = await saveMany(files);
      if (n > 0) _showNotice('已导出 $n 个文件');
    } catch (e) {
      _showNotice('导出失败：$e');
    }
  }

  Future<void> _exportZip() async {
    final done = _controller.jobs
        .where((j) => j.status == JobStatus.done && j.result != null)
        .toList();
    if (done.isEmpty || _zipping) return;
    setState(() => _zipping = true);
    try {
      final used = <String>{};
      final entries = <ZipEntry>[];
      for (final j in done) {
        final r = j.result!;
        entries.add(ZipEntry(_uniqueName(r.fileName, used), r.data));
      }
      final zip = await _buildZipInBackground(entries);
      await saveBytes(
        suggestedName: 'ncm-converted.zip',
        bytes: zip,
        typeLabel: 'ZIP 压缩包',
        extensions: ['zip'],
        mime: 'application/zip',
      );
    } catch (e) {
      _showNotice('打包失败：$e');
    } finally {
      if (mounted) setState(() => _zipping = false);
    }
  }

  String _uniqueName(String fileName, Set<String> used) {
    if (used.add(fileName)) return fileName;
    final dot = fileName.lastIndexOf('.');
    final base = dot > 0 ? fileName.substring(0, dot) : fileName;
    final ext = dot > 0 ? fileName.substring(dot) : '';
    var i = 2;
    while (true) {
      final candidate = '$base ($i)$ext';
      if (used.add(candidate)) return candidate;
      i++;
    }
  }

  /* ---------------- 试听 ---------------- */

  Future<void> _togglePlay(ConvertJob job) async {
    final res = job.result;
    if (res == null) return;
    if (job.isPlaying) {
      await _player.stop();
      _controller.setPlaying(job, false);
      return;
    }
    try {
      await _player.playJob(job, res);
      _controller.setPlaying(job, true);
    } catch (e) {
      _showNotice('无法播放：$e');
    }
  }

  /* ---------------- build ---------------- */

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      backgroundColor: Palette.windowBg,
      child: AppDropTarget(
        onEnter: () => setState(() => _dragOver = true),
        onExit: () => setState(() => _dragOver = false),
        onFiles: _onDropFiles,
        child: Stack(
          children: [
            Column(
              children: [
                Expanded(
                  child: AnimatedBuilder(
                    animation: _controller,
                    builder: (context, _) {
                      final jobs = _controller.jobs;
                      return ListView(
                        padding: EdgeInsets.zero,
                        children: [
                          _Header(
                            onPick: _pickFiles,
                          ),
                          Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: _hPad(context),
                            ),
                            child: _buildBody(jobs),
                          ),
                          const SizedBox(height: 32),
                        ],
                      );
                    },
                  ),
                ),
                AnimatedBuilder(
                  animation: _controller,
                  builder: (context, _) => _BottomBar(
                    controller: _controller,
                    zipping: _zipping,
                    onDownloadAll: _downloadAll,
                    onZip: _exportZip,
                    onClear: () {
                      _player.stop();
                      _controller.clear();
                    },
                  ),
                ),
              ],
            ),
            if (_dragOver) _DropOverlay(),
            Positioned(
              left: 0,
              right: 0,
              bottom: 72,
              child: IgnorePointer(
                ignoring: _notice == null,
                child: AnimatedOpacity(
                  opacity: _notice == null ? 0 : 1,
                  duration: const Duration(milliseconds: 180),
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xE61D1D1F),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        _notice ?? '',
                        style: sf(size: 13, color: const Color(0xFFFFFFFF)),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  double _hPad(BuildContext context) {
    final w = MediaQuery.of(context).size.width;
    return w < 720 ? 20 : 32;
  }

  Widget _buildBody(List<ConvertJob> jobs) {
    if (jobs.isEmpty) {
      return const Padding(
        padding: EdgeInsets.only(top: 8),
        child: _EmptyState(),
      );
    }
    final rows = <Widget>[];
    for (var i = 0; i < jobs.length; i++) {
      final j = jobs[i];
      rows.add(_JobRow(
        key: ValueKey(j.id),
        job: j,
        onPlay: () => _togglePlay(j),
        onDownload: () => _downloadJob(j),
        onRemove: () {
          if (j.isPlaying) _player.stop();
          _controller.removeJob(j);
        },
      ));
      if (i != jobs.length - 1) {
        rows.add(const Padding(
          padding: EdgeInsets.symmetric(horizontal: 16),
          child: _Hairline(),
        ));
      }
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Container(
        decoration: BoxDecoration(
          color: Palette.cardBg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Palette.hairline, width: 0.5),
        ),
        child: Column(children: rows),
      ),
    );
  }
}

class _Hairline extends StatelessWidget {
  const _Hairline();
  @override
  Widget build(BuildContext context) =>
      Container(height: 0.5, color: Palette.hairline);
}

/* ============================ 头部 ============================ */

class _Header extends StatelessWidget {
  const _Header({required this.onPick});
  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.of(context).size.width < 720;
    final hPad = narrow ? 20.0 : 32.0;
    return Padding(
      padding: EdgeInsets.fromLTRB(hPad, narrow ? 26 : 48, hPad, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _DiscMark(size: 26),
              const SizedBox(width: 8),
              Text(
                'NCM 解封台',
                style: sf(
                  size: 13,
                  weight: FontWeight.w600,
                  color: Palette.secondaryLabel,
                  letterSpacing: 0.2,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            '把加密的 .ncm\n变回能播的歌',
            style: sf(
              size: narrow ? 30 : 38,
              weight: FontWeight.w700,
              height: 1.18,
              letterSpacing: -0.5,
            ),
          ),
          const SizedBox(height: 12),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Text(
              '网易云音乐下载的 .ncm 文件其实是带封装加密的 MP3 或 FLAC。'
              '这里在浏览器/本机把它们解开——文件不会离开这台电脑。',
              style: sf(
                size: 15,
                height: 1.5,
                color: Palette.secondaryLabel,
              ),
            ),
          ),
          const SizedBox(height: 26),
          _DropCard(onPick: onPick),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Text(
              '全部转换在本机内存里完成，不会上传到任何服务器。',
              style: sf(size: 12, color: Palette.tertiaryLabel),
            ),
          ),
          const SizedBox(height: 22),
        ],
      ),
    );
  }
}

/// 小唱片标记。
class _DiscMark extends StatelessWidget {
  const _DiscMark({this.size = 26});
  final double size;
  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: const Color(0xFF1D1D1F),
        border: Border.all(color: const Color(0x22000000), width: 0.5),
      ),
      child: Center(
        child: Container(
          width: size * 0.3,
          height: size * 0.3,
          decoration: const BoxDecoration(
            shape: BoxShape.circle,
            color: Palette.accent,
          ),
        ),
      ),
    );
  }
}

class _DropCard extends StatefulWidget {
  const _DropCard({required this.onPick});
  final VoidCallback onPick;

  @override
  State<_DropCard> createState() => _DropCardState();
}

class _DropCardState extends State<_DropCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.of(context).size.width < 720;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onPick,
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: EdgeInsets.symmetric(
            horizontal: narrow ? 18 : 22,
            vertical: narrow ? 18 : 20,
          ),
          decoration: BoxDecoration(
            color: _hover
                ? const Color(0xFFF0F6FF)
                : Palette.cardBg,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: _hover ? Palette.accent : Palette.hairlineStrong,
              width: 0.8,
            ),
          ),
          child: Row(
            children: [
              AnimatedRotation(
                turns: _hover ? 0.12 : 0,
                duration: const Duration(milliseconds: 300),
                child: _DiscMark(size: narrow ? 44 : 52),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '选择文件，或把 .ncm 拖到这里',
                      style: sf(
                        size: narrow ? 15 : 16,
                        weight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '支持一次多选 · 自动识别 MP3 / FLAC · 自动写入歌名、歌手、专辑、封面',
                      style: sf(
                        size: 12.5,
                        color: Palette.secondaryLabel,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
              if (!narrow) ...[
                const SizedBox(width: 14),
                _PillButton(
                  label: '选择文件',
                  icon: CupertinoIcons.plus,
                  primary: true,
                  onTap: widget.onPick,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _PillButton extends StatefulWidget {
  const _PillButton({
    required this.label,
    required this.onTap,
    this.icon,
    this.primary = false,
    this.destructive = false,
    this.enabled = true,
  });

  final String label;
  final VoidCallback onTap;
  final IconData? icon;
  final bool primary;
  final bool destructive;
  final bool enabled;

  @override
  State<_PillButton> createState() => _PillButtonState();
}

class _PillButtonState extends State<_PillButton> {
  bool _hover = false;
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    Color bg;
    Color fg;
    Color border;
    if (!widget.enabled) {
      bg = const Color(0xFFF2F2F4);
      fg = Palette.placeholder;
      border = Palette.hairline;
    } else if (widget.primary) {
      bg = _down
          ? Palette.accentPressed
          : (_hover ? const Color(0xFF1A88FF) : Palette.accent);
      fg = const Color(0xFFFFFFFF);
      border = const Color(0x00000000);
    } else {
      bg = _down
          ? const Color(0xFFE5E5E8)
          : (_hover ? const Color(0xFFEDEDF0) : const Color(0xFFF5F5F7));
      fg = widget.destructive ? Palette.red : Palette.label;
      border = Palette.hairlineStrong;
    }
    return MouseRegion(
      cursor: widget.enabled
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() {
        _hover = false;
        _down = false;
      }),
      child: GestureDetector(
        onTapDown: (_) => setState(() => _down = true),
        onTapCancel: () => setState(() => _down = false),
        onTapUp: (_) => setState(() => _down = false),
        onTap: widget.enabled ? widget.onTap : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 90),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: border, width: 0.8),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.icon != null) ...[
                Icon(widget.icon, size: 14, color: fg),
                const SizedBox(width: 5),
              ],
              Text(
                widget.label,
                style: sf(size: 13, weight: FontWeight.w500, color: fg),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/* ============================ 空状态 ============================ */

class _EmptyState extends StatelessWidget {
  const _EmptyState();
  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        const SizedBox(height: 12),
        Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Palette.sunkenBg,
          ),
          child: const Icon(
            CupertinoIcons.music_note,
            size: 28,
            color: Palette.placeholder,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          '还没有文件',
          style: sf(size: 14, weight: FontWeight.w500, color: Palette.secondaryLabel),
        ),
        const SizedBox(height: 4),
        Text(
          '把 .ncm 文件拖进窗口，或点上方「选择文件」。',
          style: sf(size: 12.5, color: Palette.tertiaryLabel),
        ),
        const SizedBox(height: 12),
      ],
    );
  }
}

/* ============================ 结果行 ============================ */

class _JobRow extends StatefulWidget {
  const _JobRow({
    super.key,
    required this.job,
    required this.onPlay,
    required this.onDownload,
    required this.onRemove,
  });

  final ConvertJob job;
  final VoidCallback onPlay;
  final VoidCallback onDownload;
  final VoidCallback onRemove;

  @override
  State<_JobRow> createState() => _JobRowState();
}

class _JobRowState extends State<_JobRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final job = widget.job;
    final narrow = MediaQuery.of(context).size.width < 640;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Container(
        color: _hover ? const Color(0xFFFAFAFC) : const Color(0x00000000),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            _Thumb(job: job),
            const SizedBox(width: 14),
            Expanded(
              child: _RowInfo(job: job),
            ),
            if (narrow)
              const SizedBox(width: 8)
            else
              const SizedBox(width: 16),
            _RowActions(
              job: job,
              narrow: narrow,
              onPlay: widget.onPlay,
              onDownload: widget.onDownload,
              onRemove: widget.onRemove,
            ),
          ],
        ),
      ),
    );
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb({required this.job});
  final ConvertJob job;

  @override
  Widget build(BuildContext context) {
    final cover = job.result?.cover;
    final busy = job.status == JobStatus.working || job.status == JobStatus.queued;
    final failed = job.status == JobStatus.error;
    if (failed) {
      return Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: const Color(0x14FF3B30),
        ),
        child: const Icon(
          CupertinoIcons.exclamationmark_circle,
          size: 20,
          color: Palette.red,
        ),
      );
    }
    return ClipOval(
      child: Container(
        width: 44,
        height: 44,
        color: const Color(0xFF1D1D1F),
        child: cover != null
            ? Image.memory(
                cover.data,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => _discArt(busy),
              )
            : _discArt(busy),
      ),
    );
  }

  Widget _discArt(bool busy) {
    return Center(
      child: busy
          ? const CupertinoActivityIndicator(
              radius: 9,
              color: Color(0xFFFFFFFF),
            )
          : const SizedBox(
              width: 18,
              height: 18,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Color(0x33FFFFFF),
                ),
              ),
            ),
    );
  }
}

class _RowInfo extends StatelessWidget {
  const _RowInfo({required this.job});
  final ConvertJob job;

  @override
  Widget build(BuildContext context) {
    final status = job.status;
    final res = job.result;
    String title;
    Widget line2;
    if (status == JobStatus.error) {
      title = job.name;
      line2 = Text(
        job.error ?? '转换失败',
        style: sf(size: 12.5, color: Palette.red),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    } else if (status == JobStatus.done && res != null) {
      title = res.title.isEmpty ? job.name : res.title;
      line2 = Row(
        children: [
          if (res.artist.isNotEmpty)
            Flexible(
              child: Text(
                res.artist,
                style: sf(size: 12.5, color: Palette.secondaryLabel),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          if (res.artist.isNotEmpty && res.album.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Text('·', style: sf(color: Palette.tertiaryLabel)),
            ),
          if (res.album.isNotEmpty)
            Flexible(
              child: Text(
                res.album,
                style: sf(size: 12.5, color: Palette.secondaryLabel),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          const SizedBox(width: 8),
          _FormatTag(label: res.ext.toUpperCase()),
          const SizedBox(width: 6),
          Text(
            _fmtSize(res.data.length),
            style: sf(size: 11.5, color: Palette.tertiaryLabel),
          ),
        ],
      );
    } else {
      title = job.name;
      line2 = Text(
        status == JobStatus.working ? '正在解密…' : '排队中…',
        style: sf(size: 12.5, color: Palette.secondaryLabel),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: sf(size: 14.5, weight: FontWeight.w600),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 3),
        line2,
      ],
    );
  }

  static String _fmtSize(int n) {
    if (n < 1024) return '$n B';
    if (n < 1024 * 1024) return '${(n / 1024).toStringAsFixed(1)} KB';
    return '${(n / 1024 / 1024).toStringAsFixed(1)} MB';
  }
}

class _FormatTag extends StatelessWidget {
  const _FormatTag({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
      decoration: BoxDecoration(
        color: const Color(0x14007AFF),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: sf(
          size: 10.5,
          weight: FontWeight.w600,
          color: Palette.accent,
          letterSpacing: 0.3,
        ),
      ),
    );
  }
}

class _RowActions extends StatelessWidget {
  const _RowActions({
    required this.job,
    required this.narrow,
    required this.onPlay,
    required this.onDownload,
    required this.onRemove,
  });

  final ConvertJob job;
  final bool narrow;
  final VoidCallback onPlay;
  final VoidCallback onDownload;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    if (job.status != JobStatus.done) {
      if (job.status == JobStatus.error) {
        return _IconBtn(
          icon: CupertinoIcons.xmark,
          tooltip: '移除',
          onTap: onRemove,
        );
      }
      return const SizedBox(width: 28);
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!narrow)
          _IconBtn(
            icon: job.isPlaying
                ? CupertinoIcons.pause_fill
                : CupertinoIcons.play_fill,
            tooltip: job.isPlaying ? '暂停' : '试听',
            tinted: true,
            active: job.isPlaying,
            onTap: onPlay,
          ),
        const SizedBox(width: 4),
        _IconBtn(
          icon: CupertinoIcons.arrow_down_to_line,
          tooltip: '下载',
          onTap: onDownload,
        ),
        const SizedBox(width: 2),
        _IconBtn(
          icon: CupertinoIcons.xmark,
          tooltip: '移除',
          onTap: onRemove,
        ),
      ],
    );
  }
}

class _IconBtn extends StatefulWidget {
  const _IconBtn({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.tinted = false,
    this.active = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool tinted;
  final bool active;

  @override
  State<_IconBtn> createState() => _IconBtnState();
}

class _IconBtnState extends State<_IconBtn> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final Color fg;
    final Color bg;
    if (widget.tinted) {
      fg = const Color(0xFFFFFFFF);
      bg = widget.active
          ? Palette.accentPressed
          : (_hover ? const Color(0xFF1A88FF) : Palette.accent);
    } else {
      fg = _hover ? Palette.label : Palette.secondaryLabel;
      bg = _hover ? Palette.fill : const Color(0x00000000);
    }
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          behavior: HitTestBehavior.opaque,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 100),
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: bg,
              shape: BoxShape.circle,
            ),
            child: Icon(widget.icon, size: widget.tinted ? 14 : 16, color: fg),
          ),
        ),
      ),
    );
  }
}

/* ============================ 底部工具条 ============================ */

class _BottomBar extends StatelessWidget {
  const _BottomBar({
    required this.controller,
    required this.zipping,
    required this.onDownloadAll,
    required this.onZip,
    required this.onClear,
  });

  final ConversionController controller;
  final bool zipping;
  final VoidCallback onDownloadAll;
  final VoidCallback onZip;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final total = controller.jobs.length;
    final done = controller.doneCount;
    if (total == 0) return const SizedBox.shrink();
    return Container(
      decoration: const BoxDecoration(
        color: Color(0xF2F5F5F7),
        border: Border(
          top: BorderSide(color: Palette.hairline, width: 0.5),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            Text(
              '已解出 $done / $total 首',
              style: sf(size: 13, color: Palette.secondaryLabel),
            ),
            if (controller.isWorking) ...[
              const SizedBox(width: 10),
              const CupertinoActivityIndicator(radius: 7),
            ],
            const Spacer(),
            _PillButton(
              label: '下载全部',
              icon: CupertinoIcons.arrow_down_to_line,
              primary: true,
              enabled: done > 0,
              onTap: onDownloadAll,
            ),
            const SizedBox(width: 8),
            _PillButton(
              label: zipping ? '正在打包…' : '打包成 ZIP',
              icon: CupertinoIcons.square_stack,
              enabled: done > 0 && !zipping,
              onTap: onZip,
            ),
            const SizedBox(width: 8),
            _PillButton(
              label: '清空',
              destructive: true,
              onTap: onClear,
            ),
          ],
        ),
      ),
    );
  }
}

/* ============================ 拖放遮罩 ============================ */

/// 在后台 Isolate 里打包 ZIP。
///
/// 闭包不能捕获 `this`（State 里的 Timer 等不可跨 Isolate 发送），
/// 放在顶层避免与 _HomePageState 的闭包上下文共享。
Future<Uint8List> _buildZipInBackground(List<ZipEntry> entries) {
  return runInBackground(() => buildZip(entries));
}

class _DropOverlay extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: IgnorePointer(
        child: Container(
          color: const Color(0xCCF5F5F7),
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 28),
              decoration: BoxDecoration(
                color: Palette.cardBg,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Palette.accent, width: 1.6),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    CupertinoIcons.arrow_down_doc,
                    size: 34,
                    color: Palette.accent,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '松手开始解密',
                    style: sf(size: 16, weight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '支持 .ncm 文件，可一次拖入多个',
                    style: sf(size: 12.5, color: Palette.secondaryLabel),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
