import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/repository.dart';
import 'activity.dart';
import 'widgets.dart';

/// Après une action qui change relations, invitations ou lectures : contacts, groupes, accueil et compteurs à jour partout.
void refreshTogether(WidgetRef ref) {
  ref.invalidate(togetherProvider);
  ref.invalidate(togetherGroupsProvider);
  unawaited(ref.read(togetherActivityProvider.notifier).refresh(force: true));
}

/// Signaler ou bloquer une personne, avec les mêmes mots partout dans Together.
mixin SafetyActions<W extends ConsumerStatefulWidget> on BusyAction<W> {
  static const blockBody = 'Vos relations et échanges privés seront retirés. Une invitation de groupe peut être retirée ; '
      'si vous êtes tous deux membres actifs, vous quitterez le groupe sauf si vous en êtes propriétaire.';

  Future<bool> blockPerson(TogetherProfile person) async {
    if (!await confirmTogether(context, 'Bloquer ${person.alias} ?', blockBody) || !mounted) return false;
    final ok = await run((r) => r.blockTogether(person.id), success: 'Compte bloqué');
    if (ok && mounted) refreshTogether(ref);
    return ok;
  }

  Future<void> reportPerson(TogetherProfile person) async {
    final reason = await askReportReason(context);
    if (reason != null && mounted) await run((r) => r.reportTogether(person.id, reason), success: 'Signalement envoyé à la modération');
  }

  static List<TogetherOption<String>> optionsFor(TogetherProfile person) => [
    (icon: Icons.flag_rounded, label: 'Signaler ${person.alias}', value: 'report', danger: false),
    (icon: Icons.block_rounded, label: 'Bloquer ${person.alias}', value: 'block', danger: true),
  ];

  /// Menu « Signaler, bloquer » ; vrai si la personne vient d'être bloquée.
  Future<bool> personSafety(TogetherProfile person) async {
    final choice = await showOptions<String>(context, title: person.alias, options: optionsFor(person));
    if (!mounted || choice == null) return false;
    if (choice == 'block') return blockPerson(person);
    await reportPerson(person);
    return false;
  }
}
