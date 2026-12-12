import 'package:arcadia_expressive/material.dart';

import '../l10n/app_localizations.dart';

Future<bool> saveSetting(BuildContext context, Future<void> write) async {
  try {
    await write;
    return true;
  } catch (error) {
    if (context.mounted) {
      final l10n = AppLocalizations.of(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${l10n?.settingSaveFailed ?? 'Could not save this setting.'}\n$error',
          ),
        ),
      );
    }
    return false;
  }
}
