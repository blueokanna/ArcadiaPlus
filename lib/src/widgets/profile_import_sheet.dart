import 'package:arcadia_expressive/material.dart';

import '../l10n/app_localizations.dart';
import '../providers/layout_preferences.dart';
import '../theme/app_shapes.dart';
import 'adaptive_button.dart';
import 'app_bottom_sheet.dart';
import 'fluid_page.dart';

enum ProfileImportMethod { url, custom, file, clipboard, qr, webDav }

Future<ProfileImportMethod?> showProfileImportSheet(
  BuildContext context,
  ViewLayout layout,
) => showAppBottomSheet<ProfileImportMethod>(
  context: context,
  showDragHandle: true,
  builder: (context) => _ProfileImportSheet(layout: layout),
);

class _ProfileImportSheet extends StatelessWidget {
  const _ProfileImportSheet({required this.layout});

  final ViewLayout layout;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final options = [
      (
        ProfileImportMethod.url,
        Icons.link_rounded,
        l10n?.importUrl ?? 'Import from URL',
      ),
      (
        ProfileImportMethod.file,
        Icons.folder_open_outlined,
        l10n?.importFile ?? 'Import File',
      ),
      (
        ProfileImportMethod.clipboard,
        Icons.content_paste,
        l10n?.importClipboard ?? 'Import from Clipboard',
      ),
      (
        ProfileImportMethod.qr,
        Icons.qr_code_scanner_rounded,
        zh ? '扫码导入' : 'Scan QR code',
      ),
      (
        ProfileImportMethod.custom,
        Icons.tune_rounded,
        zh ? '自定义节点' : 'Custom nodes',
      ),
      (
        ProfileImportMethod.webDav,
        Icons.cloud_download_outlined,
        zh ? '从 WebDAV 导入' : 'Import from WebDAV',
      ),
    ];

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
          final grid =
              layout != ViewLayout.list &&
              constraints.maxWidth >=
                  (layout == ViewLayout.grid ? 276 : 308) * scale.clamp(1, 2);
          const spacing = 6.0;
          final cellWidth = (constraints.maxWidth - spacing) / 2;

          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              Text(
                l10n?.addProfile ?? 'Add Profile',
                style: theme.textTheme.titleLarge,
              ),
              Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: [
                  for (final (index, option) in options.indexed)
                    SizedBox(
                      width:
                          grid &&
                              !(options.length.isOdd &&
                                  index == options.length - 1)
                          ? cellWidth
                          : constraints.maxWidth,
                      child: MotionSection(
                        index: index,
                        child: AdaptiveButton(
                          style: FilledButton.styleFrom(
                            minimumSize: Size(48, grid ? 64 : 52),
                            shape: AppShapes.largeControl,
                            backgroundColor: colors.surfaceContainerHigh,
                            foregroundColor: colors.onSurface,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                          ),
                          onPressed: () => Navigator.pop(context, option.$1),
                          child: Row(
                            spacing: 10,
                            children: [
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  color: colors.secondaryContainer,
                                  borderRadius: AppShapes.medium,
                                ),
                                child: SizedBox.square(
                                  dimension: 32,
                                  child: Icon(
                                    option.$2,
                                    size: 18,
                                    color: colors.onSecondaryContainer,
                                  ),
                                ),
                              ),
                              Expanded(
                                child: Text(
                                  option.$3,
                                  textAlign: TextAlign.start,
                                ),
                              ),
                              if (!grid)
                                const Icon(
                                  Icons.chevron_right_rounded,
                                  size: 18,
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
