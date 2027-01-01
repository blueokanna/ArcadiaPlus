import 'package:flutter/widgets.dart';

import '../providers/navigation_preferences.dart';
import '../services/storage_service.dart' show BackgroundMode, PetalShape;
import 'app_localizations.dart';

/// The same names appear in Settings, the editor, and accessibility labels.
class AppearanceStrings {
  const AppearanceStrings({
    required this.navigation,
    required this.gaussian,
    required this.solid,
    required this.lift,
    required this.tint,
    required this.elasticity,
    required this.bottomOnWide,
    required this.reset,
    required this.background,
    required this.plain,
    required this.image,
    required this.animate,
    required this.shapes,
    required this.fallback,
    required this.highContrast,
    required this.memoryWarning,
  });

  final String navigation,
      gaussian,
      solid,
      lift,
      tint,
      elasticity,
      bottomOnWide;
  final String reset, background, plain, image, animate, fallback;
  final String highContrast, memoryWarning;
  final List<String> shapes;

  String effect(NavigationEffect value) => switch (value) {
    NavigationEffect.material => 'Material 3 Expressive',
    NavigationEffect.liquidGlass => 'Liquid Glass',
    NavigationEffect.aeroGlass => 'Aero Glass',
    NavigationEffect.gaussian => gaussian,
    NavigationEffect.solid => solid,
  };

  String mode(BackgroundMode mode) => switch (mode) {
    BackgroundMode.plain => plain,
    BackgroundMode.expressive => 'Material 3 Expressive',
    BackgroundMode.image => image,
  };

  String shape(PetalShape shape) => shapes[shape.index];

  static AppearanceStrings of(BuildContext context) {
    final locale = AppLocalizations.resolveLocale(
      Localizations.localeOf(context),
      AppLocalizations.supportedLocales,
    );
    return _strings[locale.toString()] ?? _strings['en']!;
  }

  static const _strings = {
    'zh_CN': AppearanceStrings(
      navigation: '导航栏外观',
      gaussian: '高斯模糊',
      solid: '实色',
      lift: '距底部安全区',
      tint: '着色强度',
      elasticity: '指示器弹性',
      bottomOnWide: '宽屏使用底部导航栏',
      reset: '恢复默认值',
      background: '背景',
      plain: '空白',
      image: '自定义图片',
      animate: '动态变形与旋转',
      shapes: ['花朵', '八叶草', '十二瓣', '四叶草'],
      fallback: '当前渲染器不支持折射，已保留模糊和高光。',
      highContrast: '系统高对比度模式下，导航栏使用实色。',
      memoryWarning: '系统报告内存不足，导航栏暂时使用实色，稍后自动恢复。',
    ),
    'zh_TW': AppearanceStrings(
      navigation: '導覽列外觀',
      gaussian: '高斯模糊',
      solid: '純色',
      lift: '距底部安全區',
      tint: '著色強度',
      elasticity: '指示器彈性',
      bottomOnWide: '寬螢幕使用底部導覽列',
      reset: '還原預設值',
      background: '背景',
      plain: '空白',
      image: '自訂圖片',
      animate: '動態變形與旋轉',
      shapes: ['花朵', '八葉草', '十二瓣', '四葉草'],
      fallback: '目前的算繪器不支援折射，已保留模糊和高光。',
      highContrast: '系統高對比模式下，導覽列使用純色。',
      memoryWarning: '系統回報記憶體不足，導覽列暫用純色，稍後自動恢復。',
    ),
    'en': AppearanceStrings(
      navigation: 'Navigation appearance',
      gaussian: 'Gaussian blur',
      solid: 'Solid',
      lift: 'Gap above safe area',
      tint: 'Tint strength',
      elasticity: 'Indicator elasticity',
      bottomOnWide: 'Bottom bar on wide screens',
      reset: 'Restore defaults',
      background: 'Background',
      plain: 'None',
      image: 'Custom image',
      animate: 'Morph and rotate',
      shapes: [
        'Flower',
        'Eight-leaf clover',
        'Twelve petals',
        'Four-leaf clover',
      ],
      fallback:
          'This renderer supports blur and highlights without refraction.',
      highContrast:
          'The navigation bar uses a solid color in high contrast mode.',
      memoryWarning:
          'Low memory. The navigation effect will return automatically.',
    ),
    'de': AppearanceStrings(
      navigation: 'Navigationseffekte',
      gaussian: 'Gaußscher Weichzeichner',
      solid: 'Deckend',
      lift: 'Abstand zum sicheren Bereich',
      tint: 'Tönungsstärke',
      elasticity: 'Elastizität des Indikators',
      bottomOnWide: 'Untere Leiste auf breiten Bildschirmen',
      reset: 'Standardwerte wiederherstellen',
      background: 'Hintergrund',
      plain: 'Keiner',
      image: 'Eigenes Bild',
      animate: 'Form ändern und drehen',
      shapes: [
        'Blume',
        'Achtblättriger Klee',
        'Zwölf Blütenblätter',
        'Vierblättriger Klee',
      ],
      fallback:
          'Dieser Renderer unterstützt Unschärfe und Glanz ohne Lichtbrechung.',
      highContrast:
          'Bei hohem Kontrast ist die Navigationsleiste undurchsichtig.',
      memoryWarning:
          'Wenig Speicher. Der Effekt wird automatisch wiederhergestellt.',
    ),
    'es': AppearanceStrings(
      navigation: 'Efectos de navegación',
      gaussian: 'Desenfoque gaussiano',
      solid: 'Opaco',
      lift: 'Margen sobre el área segura',
      tint: 'Intensidad del tinte',
      elasticity: 'Elasticidad del indicador',
      bottomOnWide: 'Barra inferior en pantallas anchas',
      reset: 'Restablecer valores',
      background: 'Fondo',
      plain: 'Ninguno',
      image: 'Imagen personalizada',
      animate: 'Transformar y girar',
      shapes: [
        'Flor',
        'Trébol de ocho hojas',
        'Doce pétalos',
        'Trébol de cuatro hojas',
      ],
      fallback: 'Este motor permite desenfoque y reflejos sin refracción.',
      highContrast:
          'La barra de navegación es opaca en el modo de alto contraste.',
      memoryWarning:
          'Memoria insuficiente. El efecto se restaurará automáticamente.',
    ),
    'fr': AppearanceStrings(
      navigation: 'Effets de navigation',
      gaussian: 'Flou gaussien',
      solid: 'Opaque',
      lift: 'Marge au-dessus de la zone sûre',
      tint: 'Intensité de la teinte',
      elasticity: 'Élasticité de l’indicateur',
      bottomOnWide: 'Barre inférieure sur grand écran',
      reset: 'Rétablir les valeurs par défaut',
      background: 'Arrière-plan',
      plain: 'Aucun',
      image: 'Image personnalisée',
      animate: 'Déformation et rotation',
      shapes: [
        'Fleur',
        'Trèfle à huit feuilles',
        'Douze pétales',
        'Trèfle à quatre feuilles',
      ],
      fallback: 'Ce moteur propose le flou et les reflets sans réfraction.',
      highContrast:
          'La barre de navigation est opaque en mode contraste élevé.',
      memoryWarning:
          'Mémoire insuffisante. L’effet sera rétabli automatiquement.',
    ),
    'it': AppearanceStrings(
      navigation: 'Effetti di navigazione',
      gaussian: 'Sfocatura gaussiana',
      solid: 'Opaco',
      lift: 'Margine sopra l’area sicura',
      tint: 'Intensità del colore',
      elasticity: 'Elasticità dell’indicatore',
      bottomOnWide: 'Barra inferiore sugli schermi ampi',
      reset: 'Ripristina predefiniti',
      background: 'Sfondo',
      plain: 'Nessuno',
      image: 'Immagine personalizzata',
      animate: 'Trasforma e ruota',
      shapes: ['Fiore', 'Otto foglie', 'Dodici petali', 'Quadrifoglio'],
      fallback: 'Il motore supporta sfocatura e riflessi senza rifrazione.',
      highContrast:
          'La barra di navigazione è opaca in modalità contrasto elevato.',
      memoryWarning: 'Memoria insufficiente. L’effetto verrà ripristinato automaticamente.',
    ),
    'ja': AppearanceStrings(
      navigation: 'ナビゲーション効果',
      gaussian: 'ガウスぼかし',
      solid: '不透明',
      lift: '下部の安全領域からの間隔',
      tint: '色の濃さ',
      elasticity: 'インジケーターの弾性',
      bottomOnWide: '大画面でも下部バーを使用',
      reset: '初期設定に戻す',
      background: '背景',
      plain: 'なし',
      image: 'カスタム画像',
      animate: '変形と回転',
      shapes: ['花', '八つ葉', '十二枚の花びら', '四つ葉'],
      fallback: 'この環境では屈折を除くぼかしとハイライトが有効です。',
      highContrast: 'ハイコントラストモードではナビゲーションバーが不透明になります。',
      memoryWarning: 'メモリ不足のため効果を一時停止しました。自動的に再開します。',
    ),
    'ko': AppearanceStrings(
      navigation: '탐색 표시줄 효과',
      gaussian: '가우시안 흐림',
      solid: '불투명',
      lift: '하단 안전 영역 위 여백',
      tint: '색조 강도',
      elasticity: '표시기 탄성',
      bottomOnWide: '넓은 화면에서 하단 표시줄 사용',
      reset: '기본값 복원',
      background: '배경',
      plain: '없음',
      image: '사용자 지정 이미지',
      animate: '모양 변형 및 회전',
      shapes: ['꽃', '여덟 잎 클로버', '열두 꽃잎', '네 잎 클로버'],
      fallback: '현재 렌더러는 굴절 없이 흐림과 반사광을 지원합니다.',
      highContrast: '고대비 모드에서는 탐색 표시줄이 불투명하게 표시됩니다.',
      memoryWarning: '메모리가 부족하여 효과를 일시 중지했습니다. 자동으로 복원됩니다.',
    ),
    'pt': AppearanceStrings(
      navigation: 'Efeitos de navegação',
      gaussian: 'Desfoque gaussiano',
      solid: 'Opaco',
      lift: 'Margem acima da área segura',
      tint: 'Intensidade da cor',
      elasticity: 'Elasticidade do indicador',
      bottomOnWide: 'Barra inferior em ecrãs largos',
      reset: 'Restaurar predefinições',
      background: 'Fundo',
      plain: 'Nenhum',
      image: 'Imagem personalizada',
      animate: 'Transformar e rodar',
      shapes: [
        'Flor',
        'Trevo de oito folhas',
        'Doze pétalas',
        'Trevo de quatro folhas',
      ],
      fallback: 'Este motor suporta desfoque e reflexos sem refração.',
      highContrast:
          'A barra de navegação fica opaca no modo de alto contraste.',
      memoryWarning: 'Pouca memória. O efeito será restaurado automaticamente.',
    ),
    'ru': AppearanceStrings(
      navigation: 'Эффекты навигации',
      gaussian: 'Размытие по Гауссу',
      solid: 'Непрозрачный',
      lift: 'Отступ от безопасной области',
      tint: 'Интенсивность оттенка',
      elasticity: 'Упругость индикатора',
      bottomOnWide: 'Нижняя панель на широких экранах',
      reset: 'Восстановить настройки',
      background: 'Фон',
      plain: 'Нет',
      image: 'Своё изображение',
      animate: 'Изменение формы и вращение',
      shapes: [
        'Цветок',
        'Восемь листьев',
        'Двенадцать лепестков',
        'Четыре листа',
      ],
      fallback: 'Доступны размытие и блики без преломления света.',
      highContrast: 'При высокой контрастности панель навигации непрозрачна.',
      memoryWarning: 'Недостаточно памяти. Эффект восстановится автоматически.',
    ),
  };
}
