import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/rpc/rpc_client.dart';
import '../../core/theme/app_theme.dart';
import 'project_api.dart';

/// How a file is shown instead of the text editor.
enum PreviewKind { image, svg, docx, sheet, pptx, pdf, video, audio }

const _byExt = {
  'png': PreviewKind.image,
  'jpg': PreviewKind.image,
  'jpeg': PreviewKind.image,
  'gif': PreviewKind.image,
  'webp': PreviewKind.image,
  'bmp': PreviewKind.image,
  'svg': PreviewKind.svg,
  'ico': PreviewKind.svg,
  'avif': PreviewKind.svg,
  'docx': PreviewKind.docx,
  'xlsx': PreviewKind.sheet,
  'xlsm': PreviewKind.sheet,
  'xls': PreviewKind.sheet,
  'ods': PreviewKind.sheet,
  'pptx': PreviewKind.pptx,
  'pdf': PreviewKind.pdf,
  'mp4': PreviewKind.video,
  'm4v': PreviewKind.video,
  'mov': PreviewKind.video,
  'webm': PreviewKind.video,
  'ogv': PreviewKind.video,
  '3gp': PreviewKind.video,
  'mp3': PreviewKind.audio,
  'm4a': PreviewKind.audio,
  'aac': PreviewKind.audio,
  'wav': PreviewKind.audio,
  'ogg': PreviewKind.audio,
  'oga': PreviewKind.audio,
  'opus': PreviewKind.audio,
  'flac': PreviewKind.audio,
};

/// The preview for [path], or null when it opens in the text editor.
PreviewKind? previewKindOf(String path) {
  final name = path.split('/').last;
  final dot = name.lastIndexOf('.');
  if (dot <= 0) return null;
  return _byExt[name.substring(dot + 1).toLowerCase()];
}

String _mime(String path) {
  final ext = path.substring(path.lastIndexOf('.') + 1).toLowerCase();
  return switch (ext) {
    'svg' => 'image/svg+xml',
    'ico' => 'image/x-icon',
    // QuickTime files are usually H.264 MP4 inside; Android plays them as such.
    'mp4' || 'm4v' || 'mov' => 'video/mp4',
    'webm' => 'video/webm',
    'ogv' => 'video/ogg',
    '3gp' => 'video/3gpp',
    'mp3' => 'audio/mpeg',
    'm4a' || 'aac' => 'audio/mp4',
    'wav' => 'audio/wav',
    'ogg' || 'oga' || 'opus' => 'audio/ogg',
    'flac' => 'audio/flac',
    _ => 'image/$ext',
  };
}

String _label(PreviewKind k) => switch (k) {
      PreviewKind.image || PreviewKind.svg => 'Image',
      PreviewKind.docx => 'Word document',
      PreviewKind.sheet => 'Spreadsheet',
      PreviewKind.pptx => 'Presentation',
      PreviewKind.pdf => 'PDF',
      PreviewKind.video => 'Video',
      PreviewKind.audio => 'Audio',
    };

String previewError(Object e) {
  if (e is RpcError) {
    if (e.message.contains('unknown method')) {
      return 'Update JenderalCode Desktop to view images and documents from the phone.';
    }
    return e.readable;
  }
  return '$e';
}

/// Fetches a file's bytes piece by piece with `fs.read_bytes` ([read] gets
/// the piece at an offset).
Future<Uint8List> fetchFileBytes(Future<Map<String, dynamic>> Function(int offset) read,
    {void Function(int got, int size)? onProgress}) async {
  final out = BytesBuilder(copy: false);
  var offset = 0;
  while (true) {
    final r = await read(offset);
    final data = base64Decode(r['data'] is String ? r['data'] as String : '');
    out.add(data);
    offset += data.length;
    final size = r['size'] is int ? r['size'] as int : offset;
    onProgress?.call(offset, size);
    if (r['done'] == true || data.isEmpty) break;
  }
  return out.takeBytes();
}

/// Read-only full-screen preview of an image, video, audio, PDF, Word, Excel
/// or PowerPoint file from the desktop project.
class FilePreviewScreen extends StatefulWidget {
  const FilePreviewScreen({super.key, required this.api, required this.path, required this.kind});
  final ProjectApi api;
  final String path;
  final PreviewKind kind;

  static Future<void> push(BuildContext context, ProjectApi api, String path, PreviewKind kind) =>
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => FilePreviewScreen(api: api, path: path, kind: kind),
      ));

  @override
  State<FilePreviewScreen> createState() => _FilePreviewScreenState();
}

class _FilePreviewScreenState extends State<FilePreviewScreen> {
  Uint8List? _bytes;
  String? _error;
  double? _progress;
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final gen = ++_gen;
    setState(() {
      _bytes = null;
      _error = null;
      _progress = null;
    });
    try {
      final b = await fetchFileBytes((o) => widget.api.readBytes(widget.path, o), onProgress: (got, size) {
        if (mounted && gen == _gen && size > 0) setState(() => _progress = got / size);
      });
      if (mounted && gen == _gen) setState(() => _bytes = b);
    } catch (e) {
      if (mounted && gen == _gen) setState(() => _error = previewError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final name = widget.path.split('/').last;
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(name, overflow: TextOverflow.ellipsis, style: mono(context, size: 14)),
            Text('${_label(widget.kind)} · read-only',
                style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant)),
          ],
        ),
        actions: [
          IconButton(tooltip: 'Reload', icon: const Icon(Icons.refresh), onPressed: _load),
        ],
      ),
      body: _error != null
          ? _Message(text: _error!, error: true)
          : _bytes == null
              ? _Loading(progress: _progress)
              : widget.kind == PreviewKind.image
                  ? _ImageView(bytes: _bytes!)
                  : _WebPreview(
                      key: ValueKey(_bytes),
                      bytes: _bytes!,
                      kind: widget.kind,
                      mime: _mime(widget.path),
                    ),
    );
  }
}

class _Loading extends StatelessWidget {
  const _Loading({this.progress});
  final double? progress;

  @override
  Widget build(BuildContext context) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(width: 160, child: LinearProgressIndicator(value: progress)),
            const SizedBox(height: 12),
            Text(progress == null ? 'Loading…' : 'Loading… ${(progress! * 100).round()}%'),
          ],
        ),
      );
}

class _Message extends StatelessWidget {
  const _Message({required this.text, this.error = false});
  final String text;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(text,
            textAlign: TextAlign.center, style: TextStyle(color: error ? cs.error : cs.onSurfaceVariant)),
      ),
    );
  }
}

class _ImageView extends StatelessWidget {
  const _ImageView({required this.bytes});
  final Uint8List bytes;

  @override
  Widget build(BuildContext context) => InteractiveViewer(
        maxScale: 8,
        child: Center(
          child: Image.memory(
            bytes,
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => const _Message(text: 'This image could not be decoded.', error: true),
          ),
        ),
      );
}

/// Documents render in a WebView from the bundled assets/preview page (built
/// from web_preview/). The page gets the bytes in base64 pieces and may not
/// navigate anywhere.
class _WebPreview extends StatefulWidget {
  const _WebPreview({super.key, required this.bytes, required this.kind, required this.mime});
  final Uint8List bytes;
  final PreviewKind kind;
  final String mime;

  @override
  State<_WebPreview> createState() => _WebPreviewState();
}

class _WebPreviewState extends State<_WebPreview> {
  static const _piece = 512 * 1024; // base64 characters per runJavaScript
  late final WebViewController _web;
  bool _busy = true;
  bool _sent = false;
  String? _error;
  String? _note;

  @override
  void initState() {
    super.initState();
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel('JC', onMessageReceived: _onMessage)
      ..setNavigationDelegate(NavigationDelegate(
        // Only the bundled page itself; links in documents never open.
        onNavigationRequest: (r) => r.url.startsWith('file:///android_asset/') && !_sent
            ? NavigationDecision.navigate
            : NavigationDecision.prevent,
        onPageFinished: (_) => _send(),
      ))
      ..loadFlutterAsset('assets/preview/preview.html');
  }

  Future<void> _send() async {
    if (_sent) return;
    _sent = true;
    final kind = switch (widget.kind) {
      PreviewKind.svg || PreviewKind.image => 'image',
      PreviewKind.docx => 'docx',
      PreviewKind.sheet => 'sheet',
      PreviewKind.pptx => 'pptx',
      PreviewKind.pdf => 'pdf',
      PreviewKind.video || PreviewKind.audio => 'media',
    };
    final dark = Theme.of(context).brightness == Brightness.dark;
    try {
      final b64 = base64Encode(widget.bytes);
      await _web.runJavaScript('jcBegin()');
      for (var i = 0; i < b64.length; i += _piece) {
        final end = i + _piece < b64.length ? i + _piece : b64.length;
        await _web.runJavaScript('jcAppend("${b64.substring(i, end)}")');
      }
      await _web.runJavaScript('jcRender(${jsonEncode(kind)}, ${jsonEncode(widget.mime)}, $dark)');
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '$e';
        });
      }
    }
  }

  void _onMessage(JavaScriptMessage m) {
    if (!mounted) return;
    try {
      final j = jsonDecode(m.message) as Map<String, dynamic>;
      setState(() {
        _busy = false;
        if (j['type'] == 'error') _error = 'Could not open this file: ${j['message']}';
        _note = j['note'] is String ? j['note'] as String : null;
      });
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) => Column(
        children: [
          if (_note != null)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(_note!, style: const TextStyle(fontSize: 12)),
            ),
          Expanded(
            child: Stack(
              children: [
                WebViewWidget(controller: _web),
                if (_error != null)
                  Positioned.fill(
                    child: ColoredBox(
                      color: Theme.of(context).colorScheme.surface,
                      child: _Message(text: _error!, error: true),
                    ),
                  )
                else if (_busy)
                  Positioned.fill(
                    child: ColoredBox(
                      color: Theme.of(context).colorScheme.surface,
                      child: const _Loading(),
                    ),
                  ),
              ],
            ),
          ),
        ],
      );
}
