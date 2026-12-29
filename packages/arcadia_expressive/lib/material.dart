import 'package:material_ui/material_ui.dart'
    show Colors, PredictiveBackPageTransitionsBuilder;

export 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
export 'package:material_ui/material_ui.dart' hide MaterialShapes;

const arcadiaPredictiveBackTransitions = PredictiveBackPageTransitionsBuilder(
  fallbackColor: Colors.transparent,
);
