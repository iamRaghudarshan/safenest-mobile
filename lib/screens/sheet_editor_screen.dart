/// Editing a spreadsheet from the phone.
///
/// ONE EDITOR, NOT TWO. The spreadsheet editor is the web app's (Univer, see
/// frontend/src/screens/SheetEditor.tsx on the server). Writing a second one in
/// Flutter would mean two formula engines, two ideas of what a merged cell is,
/// and a file that looks different depending on which device saved it last.
/// So the phone opens the same page in a web view, and a change made here is
/// the same file the computer opens a second later.
///
/// SIGNING THE WEB VIEW IN. A web view is a fresh browser with no session. The
/// phone asks its server for a one-time code (POST /api/auth/handoff — an
/// authenticated call), and only the CODE goes in the URL; the page swaps it
/// for a session the instant it loads and strips it from the address bar. The
/// code lives ninety seconds and dies on first use, so the URL is worthless
/// afterwards. The real token never goes in a URL, where it would sit in the
/// web view's history and in every access log between here and the computer.
///
/// LEAVING WITHOUT LOSING THE LAST KEYSTROKE. The page saves a second and a
/// half after the last edit. Closing a web view destroys the page outright, so
/// back first asks the page to save now (`__sheetFlush`) and waits — briefly —
/// for it to report 'saved' before the route pops.
///
/// DOCUMENTS USE THE SAME SCREEN. Docs (frontend DocEditor.tsx) is opened the
/// same way with `kind: 'doc'`; its page answers to `__docFlush` / `__docStatus`.
library;

import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../api.dart';
import '../lan_bridge.dart';

/// The address the web view opens: the server's own page, with a one-time
/// code and the spreadsheet to show. Pure, so the one property that matters —
/// nothing but the CODE ever goes in a URL — has a test.
Uri sheetEditorUrl(String baseUrl, String code, int id, {String kind = 'sheet'}) {
  final base = baseUrl.replaceAll(RegExp(r'/+$'), '');
  return Uri.parse('$base/').replace(queryParameters: {
    'handoff': code,
    'open': '$kind:$id',
    'embed': '1',
  });
}

/// Whether a navigation inside the editor stays on the owner's server.
bool sheetEditorMayNavigate(String baseUrl, String target) {
  final u = Uri.tryParse(target);
  final home = Uri.tryParse(baseUrl);
  if (u == null || home == null) return false;
  return u.scheme == home.scheme && u.host == home.host && u.port == home.port;
}

class SheetEditorScreen extends StatefulWidget {
  const SheetEditorScreen({
    super.key,
    required this.api,
    required this.id,
    required this.title,
    this.kind = 'sheet',
  });

  final Api api;
  final int id;
  final String title;

  /// 'sheet' (Sheets) or 'doc' (Docs): which editor the page opens.
  final String kind;

  @override
  State<SheetEditorScreen> createState() => _SheetEditorScreenState();
}

class _SheetEditorScreenState extends State<SheetEditorScreen> {
  WebViewController? _web;
  String? _error;
  bool _loading = true;
  bool _leaving = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      final r = await widget.api.post('/api/auth/handoff', {});
      final code = (r as Map)['code']?.toString() ?? '';
      if (code.isEmpty) throw ApiError(500, 'No sign-in code came back');
      final base = widget.api.baseUrl;
      // At home on plain http the page is loaded through the loopback relay
      // (Android's web view obeys network_security_config.xml, which cannot
      // name a home network — see lan_bridge.dart). The relay's origin is
      // then the server's origin as far as the page is concerned, so it is
      // the one navigation is held to.
      final url = await LanBridge.instance
          .route(sheetEditorUrl(base, code, widget.id, kind: widget.kind));
      final home = '${url.scheme}://${url.host}:${url.port}';
      if (!mounted) return;
      final c = WebViewController();
      await _harden(c);
      c
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setBackgroundColor(Colors.white)
        ..setNavigationDelegate(NavigationDelegate(
          onPageFinished: (_) {
            if (mounted) setState(() => _loading = false);
          },
          onWebResourceError: (e) {
            // Only the page itself failing is fatal; a stray asset is not.
            if (e.isForMainFrame == true && mounted) {
              setState(() => _error = 'The editor could not be reached. '
                  'Check that the computer running SafeNest is on.');
            }
          },
          // Stay on this server. A link in a cell must not turn the editor
          // into a general browser with the owner's session in it.
          onNavigationRequest: (req) => sheetEditorMayNavigate(home, req.url)
              ? NavigationDecision.navigate
              : NavigationDecision.prevent,
        ))
        ..loadRequest(url);
      if (!mounted) return;
      setState(() => _web = c);
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() => _error = e.status == 404
          ? 'Your SafeNest on the computer needs updating before '
              '${widget.kind == 'doc' ? 'documents' : 'spreadsheets'} can be edited from the phone.'
          : e.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'The editor could not be opened.');
    }
  }

  /// Close what an Android web view allows by default and this page never
  /// needs. The editor is a web page from the owner's computer; a cell can hold
  /// a link, and a page must not be able to read the app's private files
  /// (`file://`), other apps' content providers (`content://`), the phone's
  /// location, or load plain-http subresources into the https page. iOS's
  /// WKWebView has none of these doors open to begin with.
  Future<void> _harden(WebViewController c) async {
    final p = c.platform;
    if (p is! AndroidWebViewController) return;
    try {
      await p.setAllowFileAccess(false);
      await p.setAllowContentAccess(false);
      await p.setGeolocationEnabled(false);
      await p.setMixedContentMode(MixedContentMode.neverAllow);
      // No <input type=file> from inside a spreadsheet: it would hand the page
      // a picker onto the phone. Uploads go through the app's own Files.
      // Docs is the one exception, for Insert → Picture: the app's own image
      // picker answers it, so the page only ever sees the one picture chosen.
      await p.setOnShowFileSelector((params) async {
        if (widget.kind != 'doc') return <String>[];
        final r = await FilePicker.pickFiles(type: FileType.image, withData: false);
        final path = r?.files.single.path;
        return path == null ? <String>[] : <String>[Uri.file(path).toString()];
      });
    } catch (e) {
      debugPrint('[sheet-editor] could not harden the web view: $e');
    }
  }

  /// Ask the page to save now, and wait until it says it has — at most a few
  /// seconds. A page with nothing pending answers 'saved' at once.
  Future<bool> _flush() async {
    final c = _web;
    if (c == null) return true;
    try {
      final k = widget.kind;
      await c.runJavaScript('window.__${k}Flush && window.__${k}Flush()');
      final until = DateTime.now().add(const Duration(seconds: 6));
      while (DateTime.now().isBefore(until)) {
        final s = '${await c.runJavaScriptReturningResult(
            "String(window.__${k}Status || '')")}'
            .replaceAll('"', '');
        if (s == 'saved' || s == '' || s == 'loading') return true;
        if (s == 'error' || s == 'conflict' || s == 'offline') return false;
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    } catch (_) {
      // The page is gone or never loaded: nothing left to save.
      return true;
    }
    return false;
  }

  Future<void> _leave() async {
    if (_leaving) return;
    setState(() => _leaving = true);
    final ok = await _flush();
    if (!mounted) return;
    if (!ok) {
      final go = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Not saved yet'),
          content: const Text('Your last change has not reached the computer. '
              'Leave anyway and lose it, or stay and let it finish?'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Stay')),
            TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Leave')),
          ],
        ),
      );
      if (!mounted) return;
      if (go != true) {
        setState(() => _leaving = false);
        return;
      }
    }
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            tooltip: 'Back',
            onPressed: _leave,
          ),
          title: Text(widget.title, overflow: TextOverflow.ellipsis),
          actions: [
            if (_leaving)
              const Padding(
                padding: EdgeInsets.only(right: 16),
                child: Center(
                  child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2)),
                ),
              ),
          ],
        ),
        body: _error != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Text(_error!, textAlign: TextAlign.center),
                ),
              )
            : Stack(children: [
                if (_web != null) WebViewWidget(controller: _web!),
                if (_loading) const Center(child: CircularProgressIndicator()),
              ]),
      ),
    );
  }
}
