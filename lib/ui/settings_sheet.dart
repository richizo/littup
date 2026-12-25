import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:littup/l10n/l10n.dart';
import 'package:littup/l10n/locale_preference.dart';
import 'package:littup/theme/littup_themes.dart';
import 'package:littup/ui/update_dialog.dart';
import 'package:littup/update/install_origin.dart';
import 'package:littup/update/update_controller.dart';

Future<void> showSettingsSheet(
  BuildContext context,
  UpdateController controller, {
  Future<bool> Function(Uri) open = openExternal,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => SettingsSheet(controller: controller, open: open),
  );
  final s = controller.state;
  if (s is UpToDate || (s is Failed && s.release == null)) controller.dismiss();
}

class SettingsSheet extends StatefulWidget {
  final UpdateController controller;
  final Future<bool> Function(Uri) open;

  const SettingsSheet({
    super.key,
    required this.controller,
    this.open = openExternal,
  });

  @override
  State<SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends State<SettingsSheet> {
  bool _auto = true;

  @override
  void initState() {
    super.initState();
    unawaited(widget.controller.init());
    widget.controller.readAutoEnabled().then((value) {
      if (mounted) setState(() => _auto = value);
    });
  }

  Future<void> _toggle(bool value) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final failure = context.l10n.updateAutoCheckSaveFailed;
    setState(() => _auto = value);
    final saved = await widget.controller.writeAutoEnabled(value);
    if (saved) return;
    if (mounted) setState(() => _auto = !value);
    messenger?.showSnackBar(SnackBar(content: Text(failure)));
  }

  Future<void> _setLanguage(String code) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final failure = context.l10n.languageSaveFailed;
    final saved = await setLocalePreference(code.isEmpty ? null : Locale(code));
    if (!saved) messenger?.showSnackBar(SnackBar(content: Text(failure)));
  }

  Future<void> _onCheckTap() async {
    if (widget.controller.offer != null) {
      await showUpdateDialog(context, widget.controller, open: widget.open);
      return;
    }
    await widget.controller.checkNow();
    if (!mounted || widget.controller.state is! Available) return;
    await showUpdateDialog(context, widget.controller, open: widget.open);
  }

  String _format(BuildContext context, DateTime when) {
    final local = when.toLocal();
    final loc = MaterialLocalizations.of(context);
    return '${loc.formatShortDate(local)} '
        '${loc.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final c = context.lc;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: ListenableBuilder(
          listenable: widget.controller,
          builder: (context, _) {
            final s = widget.controller.state;
            final installed = widget.controller.installedVersion;
            final isStore = widget.controller.origin == InstallOrigin.store;
            final checking = s is Checking;
            final offer = widget.controller.offer;
            final last = widget.controller.lastSuccess;
            final title = offer != null
                ? l10n.updateAvailable('${offer.version}')
                : l10n.updateCheckNow;
            final subtitle = switch (s) {
              Checking() => l10n.updateChecking,
              UpToDate() => l10n.updateUpToDate,
              Failed(release: null) => updateErrorMessage(l10n, s.error),
              _ when last != null => l10n.updateLastChecked(_format(context, last)),
              _ => null,
            };
            return SingleChildScrollView(child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.settings,
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.66,
                  ),
                ),
                if (installed != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    l10n.updateInstalledVersion('$installed'),
                    style: TextStyle(fontSize: 12, color: c.textDim),
                  ),
                ],
                const SizedBox(height: 12),
                Text(l10n.language),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: ValueListenableBuilder<Locale?>(
                    valueListenable: localeNotifier,
                    builder: (context, locale, _) => SegmentedButton<String>(
                      showSelectedIcon: false,
                      segments: [
                        ButtonSegment(
                          value: '',
                          label: Text(l10n.languageSystem),
                        ),
                        const ButtonSegment(value: 'en', label: Text('English')),
                        const ButtonSegment(
                          value: 'pt',
                          label: Text('Português'),
                        ),
                      ],
                      selected: {locale?.languageCode ?? ''},
                      onSelectionChanged: (value) => _setLanguage(value.first),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                if (isStore)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      l10n.updateStoreHint,
                      style: TextStyle(fontSize: 12, color: c.textDim),
                    ),
                  )
                else
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(l10n.updateAutoCheck),
                    subtitle: Text(l10n.updateAutoCheckHint),
                    value: _auto,
                    onChanged: _toggle,
                  ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(title),
                  subtitle: subtitle == null ? null : Text(subtitle),
                  trailing: checking
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : null,
                  onTap: checking ? null : _onCheckTap,
                ),
              ],
            ));
          },
        ),
      ),
    );
  }
}
