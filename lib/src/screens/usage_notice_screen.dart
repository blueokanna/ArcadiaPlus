import 'package:arcadia_expressive/arcadia_expressive.dart';
import 'package:arcadia_expressive/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/app_localizations.dart';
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

const _german = (
  title: 'Haftungsausschluss bei rechtswidriger Nutzung',
  scope: 'Diese Bestimmung stammt vom Lizenzgeber, der im Abschnitt „Required Notice“ der Datei LICENSE genannt ist. Sie ist vom offiziellen Text der PolyForm Noncommercial License 1.0.0 unabhängig und erweitert oder ersetzt keines der darin gewährten Rechte.',
  notice: 'Soweit gesetzlich zulässig, übernimmt der Lizenzgeber keinerlei Verantwortung oder Haftung für eine rechtswidrige Nutzung der Software oder für Verluste, Schäden, Kosten, Geldbußen, Sanktionen oder sonstige Folgen, die entstehen, wenn Dritte die Software, eine geänderte Fassung oder ein darauf aufbauendes Werk rechtswidrig nutzen. Dies gilt in jeder Rechtsordnung und unabhängig von der Anspruchsgrundlage, der Kenntnis des Lizenzgebers und seiner Möglichkeit, die Nutzung zu verhindern.',
  purpose: 'Die Nutzung der Software für rechtswidrige Zwecke ist unzulässig und verstößt gegen diese Bedingungen.',
  accept: 'Ich verstehe die Risiken',
  exit: 'Beenden',
);

const _spanish = (
  title: 'Exención de responsabilidad por uso ilícito',
  scope: 'Esta cláusula la establece el licenciante identificado en el apartado Required Notice del archivo LICENSE. Es independiente del texto oficial de la PolyForm Noncommercial License 1.0.0 y no amplía ni sustituye los derechos que esta otorga.',
  notice: 'En la medida en que lo permita la ley, el licenciante declina toda responsabilidad por el uso ilícito del software y por cualquier pérdida, daño, gasto, multa, sanción u otra consecuencia del uso ilícito que un tercero haga del software, de sus modificaciones o de obras derivadas. Esta cláusula se aplica en cualquier jurisdicción, con independencia del fundamento jurídico de la reclamación y de si el licenciante conocía o podía impedir dicho uso.',
  purpose: 'El uso del software para infringir la ley no está permitido y constituye un incumplimiento de estas condiciones.',
  accept: 'Entiendo los riesgos',
  exit: 'Salir',
);

const _french = (
  title: 'Exclusion de responsabilité en cas d’utilisation illicite',
  scope: 'Le concédant désigné dans la rubrique Required Notice du fichier LICENSE a établi cette clause. Elle est indépendante du texte officiel de la PolyForm Noncommercial License 1.0.0 et ne modifie ni ne remplace les droits accordés par cette licence.',
  notice: 'Dans les limites de la loi applicable, le concédant décline toute responsabilité pour tout usage illicite du logiciel et pour toute perte, tout dommage, frais, amende, sanction ou autre conséquence de l’usage illicite par un tiers du logiciel, de ses versions modifiées ou d’œuvres dérivées. Cette disposition vaut quels que soient la juridiction et le fondement juridique de la demande, que le concédant ait eu connaissance de cet usage ou non et qu’il ait pu ou non l’empêcher.',
  purpose: 'Utiliser le logiciel pour enfreindre la loi est interdit et constitue une violation des présentes conditions.',
  accept: 'Je comprends les risques',
  exit: 'Quitter',
);

const _italian = (
  title: 'Esclusione di responsabilità per uso illecito',
  scope: 'Questa clausola è stata adottata dal licenziante indicato nella sezione Required Notice del file LICENSE. È indipendente dal testo ufficiale della PolyForm Noncommercial License 1.0.0 e non amplia né sostituisce i diritti concessi dalla licenza.',
  notice: 'Nei limiti consentiti dalla legge, il licenziante declina ogni responsabilità per qualsiasi uso illecito del software e per perdite, danni, costi, multe, sanzioni o altre conseguenze derivanti dall’uso illecito da parte di terzi del software, delle sue modifiche o di opere derivate. Ciò vale in ogni giurisdizione, a prescindere dal fondamento giuridico della richiesta e dal fatto che il licenziante fosse a conoscenza di tale uso o potesse impedirlo.',
  purpose: 'Usare il software per violare la legge è vietato e costituisce una violazione delle presenti condizioni.',
  accept: 'Comprendo i rischi',
  exit: 'Esci',
);

const _japanese = (
  title: '違法な使用に関する免責事項',
  scope: '本条項は、LICENSE ファイルの Required Notice に記載されたライセンサーが定めたものです。PolyForm Noncommercial License 1.0.0 の公式文書とは独立しており、同ライセンスが付与する権利を拡張または置換するものではありません。',
  notice: '適用法が許す範囲で、ライセンサーは、本ソフトウェアの違法な使用、または他の個人もしくは団体が本ソフトウェア、その改変版もしくは派生著作物を違法に使用したことから生じる損失、損害、費用、罰金、制裁その他の結果について、一切の責任を負いません。管轄地、請求の法的根拠、ライセンサーが当該使用を把握していたかどうか、または防止できたかどうかを問いません。',
  purpose: '本ソフトウェアを違法行為に使用することは許諾の対象外であり、本条項に違反します。',
  accept: 'リスクを理解しました',
  exit: '終了',
);

const _korean = (
  title: '불법 사용에 대한 면책',
  scope: '이 조항은 LICENSE 파일의 Required Notice에 명시된 라이선스 제공자가 정했습니다. PolyForm Noncommercial License 1.0.0 공식 문서와 별개이며, 해당 라이선스가 부여한 권리를 확대하거나 대체하지 않습니다.',
  notice: '관련 법률이 허용하는 범위에서 라이선스 제공자는 소프트웨어의 불법 사용 또는 다른 개인이나 단체가 소프트웨어, 수정본이나 파생 저작물을 불법으로 사용하여 발생한 손실, 손해, 비용, 벌금, 제재 및 그 밖의 결과에 대해 어떠한 책임도 지지 않습니다. 관할권이나 청구의 법적 근거, 라이선스 제공자가 해당 사용을 알았거나 막을 수 있었는지와 관계없이 이 조항이 적용됩니다.',
  purpose: '소프트웨어를 불법 행위에 사용하는 것은 허용된 목적에 해당하지 않으며 이 약관을 위반하는 행위입니다.',
  accept: '위험을 이해했습니다',
  exit: '종료',
);

const _portuguese = (
  title: 'Isenção de responsabilidade por uso ilícito',
  scope: 'Esta cláusula foi estabelecida pelo licenciante identificado na seção Required Notice do arquivo LICENSE. É independente do texto oficial da PolyForm Noncommercial License 1.0.0 e não amplia nem substitui os direitos concedidos pela licença.',
  notice: 'Nos limites da legislação aplicável, o licenciante se isenta de qualquer responsabilidade pelo uso ilícito do software ou por perdas, danos, custos, multas, sanções ou outras consequências do uso ilícito do software, de versões modificadas ou de obras derivadas por terceiros. Esta cláusula se aplica em qualquer jurisdição, seja qual for o fundamento jurídico da reclamação e independentemente de o licenciante ter conhecimento desse uso ou poder impedi-lo.',
  purpose: 'Usar o software para infringir a lei é proibido e constitui violação destes termos.',
  accept: 'Compreendo os riscos',
  exit: 'Sair',
);

const _russian = (
  title: 'Отказ от ответственности за незаконное использование',
  scope: 'Это условие установлено лицензиаром, указанным в разделе Required Notice файла LICENSE. Оно действует независимо от официального текста PolyForm Noncommercial License 1.0.0 и не расширяет и не заменяет права, предоставленные этой лицензией.',
  notice: 'В пределах, допускаемых законом, лицензиар не несёт какой-либо ответственности за незаконное использование программы либо за убытки, ущерб, расходы, штрафы, санкции и иные последствия незаконного использования третьими лицами программы, её модификаций или созданных на её основе произведений. Условие действует в любой юрисдикции независимо от правовых оснований требования и от того, знал ли лицензиар о таком использовании и мог ли его предотвратить.',
  purpose: 'Использование программы для нарушения закона запрещено и нарушает настоящие условия.',
  accept: 'Я понимаю риски',
  exit: 'Выйти',
);

/// Check the installation's acknowledgment before allowing profile access.
/// This preference is independent of the selected profile and UI language.
class UsageNoticeGate extends StatefulWidget {
  const UsageNoticeGate({
    super.key,
    required this.onAccepted,
    required this.onExit,
  });

  static const preferenceKey = 'usageNoticeAcknowledged';

  static Future<bool> hasAcknowledgment() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      return preferences.get(preferenceKey) == true;
    } catch (_) {
      // An inaccessible store must never imply acknowledgment.
      return false;
    }
  }

  final void Function({required bool restored}) onAccepted;
  final VoidCallback onExit;

  @override
  State<UsageNoticeGate> createState() => _UsageNoticeGateState();
}

class _UsageNoticeGateState extends State<UsageNoticeGate> {
  bool _loading = true;
  bool _saving = false;
  bool _saveFailed = false;

  @override
  void initState() {
    super.initState();
    _restore();
  }

  Future<void> _restore() async {
    final restored = await UsageNoticeGate.hasAcknowledgment();
    if (!mounted) return;
    if (restored) {
      widget.onAccepted(restored: true);
    } else {
      setState(() => _loading = false);
    }
  }

  Future<void> _confirm() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _saveFailed = false;
    });
    try {
      final preferences = await SharedPreferences.getInstance();
      try {
        if (!await preferences.setBool(UsageNoticeGate.preferenceKey, true)) {
          throw StateError('Could not save acknowledgment');
        }
      } catch (_) {
        // The preferences plugin updates its cache before the write completes.
        await preferences.remove(UsageNoticeGate.preferenceKey);
        rethrow;
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveFailed = true;
      });
      return;
    }
    if (mounted) widget.onAccepted(restored: false);
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const SizedBox.shrink();
    return MaterialApp(
      title: 'ArcadiaPlus',
      debugShowCheckedModeBanner: false,
      theme: UsageNoticeScreen.theme(Brightness.light),
      darkTheme: UsageNoticeScreen.theme(Brightness.dark),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      localeResolutionCallback: AppLocalizations.resolveLocale,
      home: UsageNoticeScreen(
        onAccept: _confirm,
        onExit: widget.onExit,
        saving: _saving,
        saveFailed: _saveFailed,
      ),
    );
  }
}

class UsageNoticeScreen extends StatelessWidget {
  const UsageNoticeScreen({
    super.key,
    required this.onAccept,
    required this.onExit,
    this.saving = false,
    this.saveFailed = false,
  });

  final VoidCallback onAccept;
  final VoidCallback onExit;
  final bool saving;
  final bool saveFailed;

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
      Locale(languageCode: 'de') => _german,
      Locale(languageCode: 'es') => _spanish,
      Locale(languageCode: 'fr') => _french,
      Locale(languageCode: 'it') => _italian,
      Locale(languageCode: 'ja') => _japanese,
      Locale(languageCode: 'ko') => _korean,
      Locale(languageCode: 'pt') => _portuguese,
      Locale(languageCode: 'ru') => _russian,
      Locale(languageCode: 'zh', countryCode: 'TW') => _traditional,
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
                              if (saveFailed)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 12),
                                  child: Semantics(
                                    liveRegion: true,
                                    child: Text(
                                      AppLocalizations.of(context)!
                                          .settingSaveFailed,
                                      style: text.bodyMedium?.copyWith(
                                        color: colors.error,
                                      ),
                                    ),
                                  ),
                                ),
                              Align(
                                alignment: AlignmentDirectional.centerEnd,
                                child: OverflowBar(
                                  spacing: 12,
                                  overflowSpacing: 8,
                                  alignment: MainAxisAlignment.end,
                                  overflowAlignment: OverflowBarAlignment.end,
                                  children: [
                                    OutlinedButton(
                                      onPressed: saving ? null : onExit,
                                      style: OutlinedButton.styleFrom(
                                        minimumSize: const Size(88, 48),
                                      ),
                                      child: Text(copy.exit),
                                    ),
                                    FilledButton.icon(
                                      onPressed: saving ? null : onAccept,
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
