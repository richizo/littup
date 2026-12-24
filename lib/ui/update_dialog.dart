import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:littup/l10n/l10n.dart';
import 'package:littup/theme/littup_themes.dart';
import 'package:littup/update/install_origin.dart';
import 'package:littup/update/update_controller.dart';
import 'package:littup/update/update_error.dart';

Future<bool> openExternal(Uri url) =>
    launchUrl(url, mode: LaunchMode.externalApplication);

String updateErrorMessage(AppLocalizations l10n, UpdateError error) =>
    switch (error) {
      UpdateError.offline => l10n.updateErrorOffline,
      UpdateError.rateLimited => l10n.updateErrorRateLimited,
      UpdateError.invalidResponse => l10n.updateErrorResponse,
      UpdateError.download => l10n.updateErrorDownload,
      UpdateError.integrity => l10n.updateErrorIntegrity,
      UpdateError.untrusted => l10n.updateErrorUntrusted,
      UpdateError.blocked => l10n.updateErrorBlocked,
      UpdateError.incompatible => l10n.updateErrorIncompatible,
      UpdateError.storage => l10n.updateErrorStorage,
      UpdateError.aborted ||
      UpdateError.cannotOpen ||
      UpdateError.unknown => l10n.updateErrorUnknown,
    };

Future<void> showUpdateDialog(
  BuildContext context,
  UpdateController controller, {
  Future<bool> Function(Uri) open = openExternal,
}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => UpdateDialog(controller: controller, open: open),
);

class UpdateDialog extends StatefulWidget {
  final UpdateController controller;
  final Future<bool> Function(Uri) open;

  const UpdateDialog({
    super.key,
    required this.controller,
    this.open = openExternal,
  });

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  bool _closing = false;
  // The route animates out after the pop; the content stays as it was so the
  // state change that follows does not flash another screen.
  Widget? _frozen;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_closeWhenDone);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_closeWhenDone);
    super.dispose();
  }

  // The offer is over (declined, page opened, installed): nothing left to show.
  void _closeWhenDone() {
    final s = widget.controller.state;
    if (_closing || !mounted) return;
    if (s is Idle || s is UpToDate || s is Checking) {
      _closing = true;
      Navigator.of(context).pop();
    }
  }

  // Pop first: dismissing first would flash the offer for a frame.
  void _close() {
    if (_closing || !mounted) return;
    _closing = true;
    Navigator.of(context).pop();
    widget.controller.dismiss();
  }

  // System back and any other pop that did not come from a button.
  void _popped(bool didPop, Object? result) {
    if (!didPop || _closing) return;
    _closing = true;
    widget.controller.dismiss();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        if (_closing && _frozen != null) return _frozen!;
        final s = widget.controller.state;
        return _frozen = PopScope(
          canPop: s is! Downloading && s is! Verifying,
          onPopInvokedWithResult: _popped,
          child: switch (s) {
            Available() => _available(context, s),
            AwaitingPermission() => _permission(context),
            Downloading() => _downloading(context, s),
            Verifying() || ReadyToInstall() => _busy(context),
            Installing() => _installing(context, s),
            Failed() => _failed(context, s),
            _ => const SizedBox.shrink(),
          },
        );
      },
    );
  }

  Widget _available(BuildContext context, Available s) {
    final l10n = context.l10n;
    final c = context.lc;
    final release = s.release;
    final origin = widget.controller.origin;
    final installed = widget.controller.installedVersion;
    final date = MaterialLocalizations.of(
      context,
    ).formatShortDate(release.publishedAt.toLocal());
    final yesLabel = switch (origin) {
      InstallOrigin.store => l10n.updateOpenStore,
      InstallOrigin.sideload when release.apk != null => l10n.yes,
      _ => l10n.updateOpenPage,
    };
    final small = TextStyle(fontSize: 12, color: c.textDim);
    return AlertDialog(
      scrollable: true,
      title: Text(l10n.updateQuestion('${release.version}')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (installed != null)
            Text(l10n.updateInstalledVersion('$installed'), style: small),
          Text(l10n.updatePublishedOn(date), style: small),
          if (origin == InstallOrigin.store) ...[
            const SizedBox(height: 8),
            Text(l10n.updateStoreHint, style: small),
          ],
          const SizedBox(height: 16),
          Text(
            l10n.updateChangelog,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 200),
            child: SingleChildScrollView(
              child: Text(
                release.changelog.isEmpty
                    ? l10n.updateNoChangelog
                    : release.changelog,
                style: const TextStyle(fontSize: 13),
              ),
            ),
          ),
          TextButton(
            onPressed: () => _openPage(release.pageUri),
            child: Text(l10n.updateViewOnGitHub),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: widget.controller.decline,
          child: Text(l10n.no),
        ),
        FilledButton(
          onPressed: widget.controller.accept,
          child: Text(yesLabel),
        ),
      ],
    );
  }

  Future<void> _openPage(Uri uri) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final message = context.l10n.couldNotOpen('$uri');
    var opened = false;
    try {
      opened = await widget.open(uri);
    } catch (_) {}
    if (!opened) messenger?.showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _permission(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      content: Text(l10n.updatePermission),
      actions: [
        TextButton(onPressed: _close, child: Text(l10n.cancel)),
        FilledButton(
          onPressed: widget.controller.openInstallSettings,
          child: Text(l10n.updateOpenSettings),
        ),
      ],
    );
  }

  Widget _downloading(BuildContext context, Downloading s) {
    final l10n = context.l10n;
    String mb(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(0);
    return AlertDialog(
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LinearProgressIndicator(
            value: s.total == 0 ? null : s.received / s.total,
          ),
          const SizedBox(height: 8),
          Text(l10n.updateDownloading(mb(s.received), mb(s.total))),
        ],
      ),
      actions: [
        TextButton(
          onPressed: widget.controller.cancelDownload,
          child: Text(l10n.cancel),
        ),
      ],
    );
  }

  Widget _busy(BuildContext context) =>
      _spinner(context, context.l10n.updateVerifying);

  Widget _spinner(BuildContext context, String text) => AlertDialog(
    content: Row(
      children: [
        const SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator(strokeWidth: 3),
        ),
        const SizedBox(width: 16),
        Expanded(child: Text(text)),
      ],
    ),
  );

  Widget _installing(BuildContext context, Installing s) {
    final l10n = context.l10n;
    if (!s.promptShown) return _spinner(context, l10n.updatePreparing);
    return AlertDialog(
      content: Text(l10n.updateInstalling),
      actions: [
        TextButton(onPressed: _close, child: Text(l10n.close)),
        FilledButton(
          onPressed: widget.controller.accept,
          child: Text(l10n.tryAgain),
        ),
      ],
    );
  }

  Widget _failed(BuildContext context, Failed s) {
    final l10n = context.l10n;
    final retry = s.release != null && s.error != UpdateError.untrusted;
    final message = s.error == UpdateError.cannotOpen && s.openTarget != null
        ? l10n.couldNotOpen('${s.openTarget}')
        : updateErrorMessage(l10n, s.error);
    return AlertDialog(
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(message),
          if (s.code != null) ...[
            const SizedBox(height: 8),
            Text(
              s.code!,
              style: TextStyle(
                fontFamily: 'JetBrains Mono',
                fontSize: 11,
                color: context.lc.textDim,
              ),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(onPressed: _close, child: Text(l10n.close)),
        if (retry)
          FilledButton(
            onPressed: widget.controller.accept,
            child: Text(l10n.tryAgain),
          ),
      ],
    );
  }
}
