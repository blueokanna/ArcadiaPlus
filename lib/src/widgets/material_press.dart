import 'package:arcadia_expressive/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:arcadiaplus/src/widgets/spring_press.dart';

import '../utils/animation_utils.dart';

typedef MaterialInteraction = ({bool pressed, bool focused, bool hovered});

/// Native Material buttons own gestures and semantics; this decorator observes
/// their pressed state so touch, keyboard and cancellation share one response.
class MaterialPress extends StatefulWidget {
  const MaterialPress({
    super.key,
    required this.enabled,
    required this.builder,
    this.statesController,
    this.scale = true,
  });
  final bool enabled;
  final bool scale;
  final WidgetStatesController? statesController;
  final Widget Function(WidgetStatesController, MaterialInteraction) builder;

  @override
  State<MaterialPress> createState() => _MaterialPressState();
}

class _MaterialPressState extends State<MaterialPress> {
  WidgetStatesController? _internalStates;
  WidgetStatesController get _states =>
      widget.statesController ?? (_internalStates ??= WidgetStatesController());
  late MaterialInteraction _interaction;
  bool _updateScheduled = false;

  MaterialInteraction get _nextInteraction {
    final states = _states.value;
    return (
      pressed: widget.enabled && states.contains(WidgetState.pressed),
      focused: !widget.scale && states.contains(WidgetState.focused),
      hovered: !widget.scale && states.contains(WidgetState.hovered),
    );
  }

  @override
  void initState() {
    super.initState();
    _states.addListener(_syncPressed);
    _interaction = _nextInteraction;
  }

  @override
  void didUpdateWidget(MaterialPress oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.statesController != widget.statesController) {
      (oldWidget.statesController ?? _internalStates)!.removeListener(
        _syncPressed,
      );
      _states.addListener(_syncPressed);
    }
    _interaction = _nextInteraction;
  }

  void _syncPressed() {
    final interaction = _nextInteraction;
    if (_interaction == interaction) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      if (!_updateScheduled) {
        _updateScheduled = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _updateScheduled = false;
          if (mounted) _syncPressed();
        });
      }
      return;
    }
    if (interaction.pressed && !_interaction.pressed) {
      AnimationUtils.selectionHaptic();
    }
    setState(() => _interaction = interaction);
  }

  @override
  void dispose() {
    _states.removeListener(_syncPressed);
    _internalStates?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final child = widget.builder(_states, _interaction);
    return widget.scale
        ? SpringPress(pressed: _interaction.pressed, child: child)
        : child;
  }
}
