import 'package:arcadia_expressive/arcadia_expressive.dart';
import 'package:arcadia_expressive/material.dart';

import '../theme/app_shapes.dart';
import '../theme/app_theme.dart';
import '../theme/app_typography.dart';
import '../widgets/expressive_shape.dart';

const _english = (
  title: 'No Responsibility for Unlawful Use',
  scope: 'This term is adopted by the licensor identified in the Required Notice in the LICENSE file. It is separate from the official PolyForm Noncommercial License 1.0.0 and neither extends nor replaces any rights granted under that license.',
  notice: 'As far as the law allows, the licensor takes no responsibility and accepts no liability, of any kind and under any legal claim, for any use of the software that is unlawful, or for any loss, damage, cost, penalty, sanction or other consequence arising from any other person or entity using the software, or any change or new work based on it, to break the law — in any jurisdiction, whether or not the licensor knew of that use, and whether or not the licensor could have prevented it.',
  purpose: 'Using the software to break the law is not a permitted purpose, and doing so is a violation of these terms.',
  accept: 'I understand the risks',
  exit: 'Exit',
);

const _simplified = (
  title: '违法使用免责',
  scope: '本节由 LICENSE 中 Required Notice 所列的许可方制定，独立于 PolyForm Noncommercial License 1.0.0 的官方文本。其效力不扩张或取代该许可证授予的任何权利。',
  notice: '在适用法律允许的范围内，许可方对任何违法使用本软件的行为，或任何其他自然人或实体使用本软件、其修改版本或基于本软件创作的新作品实施违法行为所引起的任何损失、损害、费用、罚款、制裁或其他后果，均不承担任何性质的责任。无论适用何地的管辖规则、请求基于何种法律依据，也无论许可方是否知悉或有能力阻止该等使用，均适用本条款。',
  purpose: '利用本软件实施违法行为不属于许可用途，且构成对本条款的违反。',
  accept: '已知风险，继续',
  exit: '退出',
);

const _traditional = (
  title: '違法使用免責',
  scope: '本節由 LICENSE 中 Required Notice 所列的授權方制定，獨立於 PolyForm Noncommercial License 1.0.0 的官方文本。其效力不擴張或取代該授權條款授予的任何權利。',
  notice: '在適用法律允許的範圍內，授權方對任何違法使用本軟體的行為，或任何其他自然人或實體使用本軟體、其修改版本或依本軟體創作的新著作實施違法行為所引起的任何損失、損害、費用、罰款、制裁或其他後果，均不承擔任何性質的責任。無論適用何地的管轄規則、請求基於何種法律依據，也無論授權方是否知悉或有能力阻止該等使用，均適用本條款。',
  purpose: '利用本軟體實施違法行為不屬於授權用途，且構成對本條款的違反。',
  accept: '已知風險，繼續',
  exit: '退出',
);

class UsageNoticeScreen extends StatelessWidget {
  const UsageNoticeScreen({
    super.key,
    required this.onAccept,
    required this.onExit,
  });

  final VoidCallback onAccept;
  final VoidCallback onExit;

  static ThemeData theme(Brightness brightness) => expressiveTheme(
    ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: AppTheme.getThemeSeedColor(AppTheme.defaultTheme),
        brightness: brightness,
        dynamicSchemeVariant: DynamicSchemeVariant.expressive,
      ),
      fontFamily: AppTypography.system.family,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final copy = switch (locale) {
      Locale(languageCode: 'zh', countryCode: 'TW' || 'HK' || 'MO') =>
        _traditional,
      Locale(languageCode: 'zh', scriptCode: 'Hant') => _traditional,
      Locale(languageCode: 'zh') => _simplified,
      _ => _english,
    };
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final text = theme.textTheme;

    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: colors.surface,
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) => Scrollbar(
              child: SingleChildScrollView(
                primary: true,
                padding: const EdgeInsets.all(20),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: (constraints.maxHeight - 40).clamp(
                      0.0,
                      double.infinity,
                    ),
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 660),
                      child: Material(
                        color: colors.surfaceContainerLow,
                        shape: AppShapes.card,
                        child: Padding(
                          padding: EdgeInsets.all(
                            constraints.maxWidth >= 600 ? 36 : 20,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              AnimatedExpressiveShape(
                                progress: 1,
                                child: ColoredBox(
                                  color: colors.tertiaryContainer,
                                  child: Padding(
                                    padding: const EdgeInsets.all(18),
                                    child: Icon(
                                      Icons.gpp_maybe_outlined,
                                      color: colors.onTertiaryContainer,
                                      size: 32,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 20),
                              Semantics(
                                header: true,
                                child: Text(
                                  copy.title,
                                  style: text.headlineMedium,
                                ),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                copy.scope,
                                style: text.bodyMedium?.copyWith(
                                  color: colors.onSurfaceVariant,
                                  height: 1.5,
                                ),
                              ),
                              const SizedBox(height: 20),
                              SelectionArea(
                                child: Container(
                                  width: double.infinity,
                                  decoration: ShapeDecoration(
                                    color: colors.surfaceContainerHigh,
                                    shape: AppShapes.control,
                                  ),
                                  padding: const EdgeInsets.all(18),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        copy.notice,
                                        style: text.bodyLarge?.copyWith(
                                          height: 1.5,
                                        ),
                                      ),
                                      const SizedBox(height: 12),
                                      Text(
                                        copy.purpose,
                                        style: text.bodyLarge?.copyWith(
                                          height: 1.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(height: 24),
                              Align(
                                alignment: AlignmentDirectional.centerEnd,
                                child: OverflowBar(
                                  spacing: 12,
                                  overflowSpacing: 8,
                                  alignment: MainAxisAlignment.end,
                                  overflowAlignment: OverflowBarAlignment.end,
                                  children: [
                                    OutlinedButton(
                                      onPressed: onExit,
                                      style: OutlinedButton.styleFrom(
                                        minimumSize: const Size(88, 48),
                                      ),
                                      child: Text(copy.exit),
                                    ),
                                    FilledButton.icon(
                                      onPressed: onAccept,
                                      style: FilledButton.styleFrom(
                                        minimumSize: const Size(88, 48),
                                      ),
                                      icon: const Icon(Icons.check_rounded),
                                      label: Text(copy.accept),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
