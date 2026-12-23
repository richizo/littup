import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:littup/l10n/l10n.dart';

import '../../theme/littup_themes.dart';

final _projectUrl = Uri.parse('https://github.com/richizo/littup');

Future<bool> _openInBrowser(Uri url) =>
    launchUrl(url, mode: LaunchMode.externalApplication);

/// Installed version (from pubspec.yaml at build time), linking to the project.
class VersionLink extends StatefulWidget {
  final Future<bool> Function(Uri url) open;

  const VersionLink({super.key, this.open = _openInBrowser});

  @override
  State<VersionLink> createState() => _VersionLinkState();
}

class _VersionLinkState extends State<VersionLink> {
  late final Future<PackageInfo> _info = PackageInfo.fromPlatform();

  Future<void> _openProject() async {
    final messenger = ScaffoldMessenger.of(context);
    final message = context.l10n.couldNotOpen('$_projectUrl');
    var opened = false;
    try {
      opened = await widget.open(_projectUrl);
    } catch (_) {}
    if (opened) return;
    messenger.showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dim = Theme.of(context).extension<LittupColors>()?.textDim;
    return FutureBuilder<PackageInfo>(
      future: _info,
      builder: (context, snapshot) {
        final version = snapshot.data?.version;
        return Center(
          child: TextButton(
            onPressed: _openProject,
            child: Text(
              version == null ? 'littup' : 'littup $version',
              style: TextStyle(
                fontFamily: 'JetBrains Mono',
                fontSize: 12,
                color: dim,
                decoration: TextDecoration.underline,
              ),
            ),
          ),
        );
      },
    );
  }
}
