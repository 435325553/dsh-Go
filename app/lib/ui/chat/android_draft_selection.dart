import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Some Android keyboards set Shift only in the arrow's metaState. Flutter
/// doesn't synthesize a physical modifier for virtual keyboards. Run the
/// editor's own selection action before an @ picker consumes the arrow.
bool extendAndroidDraftSelection(KeyEvent event) {
  if (defaultTargetPlatform != TargetPlatform.android || event is KeyUpEvent) return false;
  // An external keyboard can also lose Ctrl-up across an IME change. Use
  // the current Android event's metaState, without resetting global keys.
  final keyboard = HardwareKeyboard.instance;
  // ignore: deprecated_member_use
  final pressed = RawKeyboard.instance.keysPressed;
  final staleCtrl =
      keyboard.isControlPressed &&
      pressed.contains(event.logicalKey) &&
      !pressed.contains(LogicalKeyboardKey.controlLeft) &&
      !pressed.contains(LogicalKeyboardKey.controlRight);
  final rawShift = pressed.contains(LogicalKeyboardKey.shiftLeft) || pressed.contains(LogicalKeyboardKey.shiftRight);
  if (!staleCtrl && (keyboard.isShiftPressed || !rawShift)) return false;
  final collapse = !keyboard.isShiftPressed && !rawShift;
  final intent = switch (event.logicalKey) {
    LogicalKeyboardKey.arrowLeft => ExtendSelectionByCharacterIntent(forward: false, collapseSelection: collapse),
    LogicalKeyboardKey.arrowRight => ExtendSelectionByCharacterIntent(forward: true, collapseSelection: collapse),
    LogicalKeyboardKey.arrowUp => ExtendSelectionVerticallyToAdjacentLineIntent(
      forward: false,
      collapseSelection: collapse,
    ),
    LogicalKeyboardKey.arrowDown => ExtendSelectionVerticallyToAdjacentLineIntent(
      forward: true,
      collapseSelection: collapse,
    ),
    LogicalKeyboardKey.backspace when staleCtrl => const DeleteCharacterIntent(forward: false),
    LogicalKeyboardKey.delete when staleCtrl => const DeleteCharacterIntent(forward: true),
    _ => null,
  };
  if (intent == null) return false;
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return false;
  Actions.maybeInvoke(context, intent);
  return true;
}
