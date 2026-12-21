import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// Hosts a page the POS opens in a new window (e.g. an invoice payment
/// link) in its own screen. It shares the WebView cookie jar, so the Odoo
/// session/db is known, while the POS WebView underneath stays on its
/// current screen - loading such a page in the POS WebView itself would
/// look like "left the POS" and bounce the user to the Shop list.
class PosPopupScreen extends StatefulWidget {
  final URLRequest request;
  const PosPopupScreen({super.key, required this.request});

  static const routeName = 'pos_popup';

  /// Closes every popup on top of the POS in one go, so a duplicate popup
  /// can never leave the user needing a second tap.
  static void close(BuildContext context) => Navigator.of(context)
      .popUntil((route) => route.settings.name != routeName);

  @override
  State<PosPopupScreen> createState() => _PosPopupScreenState();
}

class _PosPopupScreenState extends State<PosPopupScreen> {
  double _progress = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.close),
          onPressed: () => PosPopupScreen.close(context),
        ),
        bottom: _progress < 1
            ? PreferredSize(
                preferredSize: const Size.fromHeight(2),
                child: LinearProgressIndicator(value: _progress),
              )
            : null,
      ),
      body: SafeArea(
        child: InAppWebView(
          initialUrlRequest: widget.request,
          initialSettings: InAppWebViewSettings(
            javaScriptCanOpenWindowsAutomatically: true,
          ),
          onProgressChanged: (_, p) => setState(() => _progress = p / 100),
          onCloseWindow: (_) {
            if (mounted) PosPopupScreen.close(context);
          },
        ),
      ),
    );
  }
}
