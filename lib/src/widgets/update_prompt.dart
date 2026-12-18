import 'package:arcadia_expressive/material.dart';

import 'adaptive_dialog.dart';

import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:arcadiaplus/src/l10n/app_localizations.dart';
import 'package:arcadiaplus/src/providers/update_provider.dart';
import 'package:arcadiaplus/src/services/update_service.dart';
import 'package:arcadiaplus/src/utils/update_error_messages.dart';

class UpdatePromptHost extends StatefulWidget {
  const UpdatePromptHost({required this.child, super.key});

  final Widget child;

  @override
  State<UpdatePromptHost> createState() => _UpdatePromptHostState();
}

class _UpdatePromptHostState extends State<UpdatePromptHost> {
  String? _shownTag;

  @override
  Widget build(BuildContext context) {
    final updater = context.watch<UpdateProvider>();
    final update = updater.availableUpdate;
    if (update != null && _shownTag != update.tag) {
      _shownTag = update.tag;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && updater.availableUpdate?.tag == update.tag) {
          showAvailableUpdateDialog(context, update.tag);
        }
      });
    }
    return widget.child;
  }
}

Future<void> showAvailableUpdateDialog(BuildContext context, String tag) =>
    AdaptiveDialog.show<void>(
      context: context,
      builder: (_) => _UpdateDialog(tag: tag),
    );

/// The one-time prompt for a release found at startup.
///
/// It stays open through the download and the install handoff and reports an
/// installer refusal in place, because the alternative — closing on the tap
/// and leaving the background work unobservable — is how an install that
/// silently failed reads as an update that cannot be installed at all.
class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog({required this.tag});

  /// The release tag this dialog was opened for, so a later check that found
  /// a different release cannot repurpose a stale dialog.
  final String tag;

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  bool _popped = false;
  bool _requestedInstall = false;

  @override
  Widget build(BuildContext context) {
    final updater = context.watch<UpdateProvider>();
    final l10n = AppLocalizations.of(context);
    final update = updater.availableUpdate;
    if (update == null || update.tag != widget.tag) {
      _dismiss();
      return const SizedBox.shrink();
    }

    final state = updater.state;
    final busy = updater.busy;
    final error = updater.installError;
    final result = updater.installResult;
    final package = updater.activePackage;
    final guidance = describeUpdateAvailability(l10n, update);
    final manualPath = result == UpdateInstallResult.manualInstallation
        ? updater.downloadedPath
        : null;

    if (_requestedInstall &&
        result == UpdateInstallResult.installerOpened &&
        package == UpdatePackage.apk) {
      _dismiss();
    }

    return AlertDialog(
      scrollable: true,
      icon: const Icon(Icons.system_update_alt_rounded),
      title: Text('ArcadiaPlus ${update.version}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (state == UpdateState.downloading) ...[
            Text(
              l10n?.downloadingProgress(
                    (updater.downloadProgress * 100).round(),
                  ) ??
                  'Downloading',
            ),
            const SizedBox(height: 12),
            LinearProgressIndicator(
              value: updater.downloadProgress == 0
                  ? null
                  : updater.downloadProgress,
            ),
          ] else if (state == UpdateState.installing)
            Text(l10n?.openingInstaller ?? 'Opening installer')
          else if (state == UpdateState.error)
            Text(
              error != null
                  ? describeUpdateInstallError(l10n, error)
                  : (l10n?.updateFailed(updater.lastError.toString()) ??
                        'Update failed: ${updater.lastError}'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            )
          else if (result != null && package != null) ...[
            Text(describeUpdateResult(l10n, package, result)),
            if (manualPath != null) ...[
              const SizedBox(height: 12),
              SelectableText(manualPath),
            ],
          ] else ...[
            Text(
              l10n?.publishedOn(
                    update.publishedAt.toLocal().toString().split('.').first,
                  ) ??
                  'Published ${update.publishedAt.toLocal()}',
            ),
            if (guidance != null) ...[
              const SizedBox(height: 12),
              Text(guidance),
            ],
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context),
          child: Text(
            result != null ? l10n?.close ?? 'Close' : l10n?.cancel ?? 'Cancel',
          ),
        ),
        if (!busy && (!update.canDownload || state == UpdateState.error))
          TextButton(
            onPressed: () => launchUrl(
              update.releasePage,
              mode: LaunchMode.externalApplication,
            ),
            child: Text(l10n?.openReleasesPage ?? 'Open the releases page'),
          ),
        if (!busy && updater.canUseFallback)
          TextButton(
            onPressed: () => updater.downloadAndInstall(useFallback: true),
            child: Text(diskImageFallbackLabel(l10n)),
          ),
        if (update.canDownload && result == null)
          FilledButton.icon(
            onPressed: busy
                ? null
                : () {
                    _requestedInstall = true;
                    updater.downloadAndInstall();
                  },
            icon: const Icon(Icons.download_rounded),
            label: Text(updateActionLabel(l10n, update.asset!.package)),
          ),
      ],
    );
  }

  void _dismiss() {
    if (_popped) return;
    _popped = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop();
      }
    });
  }
}
