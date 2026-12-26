import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme.dart';

/// Temps d'affichage d'un message court : 4 s au moins, davantage s'il est long à lire.
@visibleForTesting
Duration messageDuration(String msg) => Duration(milliseconds: (2500 + msg.length * 70).clamp(4000, 12000));

void _show(BuildContext context, String msg, IconData? icon) {
  final p = context.palette;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      duration: messageDuration(msg),
      content: icon == null
          ? Text(msg)
          : Row(children: [
              ExcludeSemantics(child: Icon(icon, color: p.surface)),
              const SizedBox(width: 12),
              Expanded(child: Text(msg)),
            ]),
    ));
}

/// Information ou échec. Pour une action réussie, préférer [showDone].
void showMessage(BuildContext context, String msg) => _show(context, msg, null);

/// Action réussie : une coche, le texte, et une vibration légère (Android la coupe si la personne l'a désactivée).
void showDone(BuildContext context, String msg) {
  HapticFeedback.lightImpact();
  _show(context, msg, Icons.check_circle_rounded);
}
