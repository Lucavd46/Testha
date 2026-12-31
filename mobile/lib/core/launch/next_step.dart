import '../../seuil.dart';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../api/api_client.dart';
import '../api/repository.dart';
import '../auth/token_storage.dart' show TokenStorage;
import '../offline/offline_cache.dart';
import '../settings/app_settings.dart';

const _channel = MethodChannel('app.unlimited/launch');
bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// Prochaine étape, telle que le serveur la donne pour le widget.
typedef WidgetStep = ({String title, String? location, DateTime start, DateTime end, DateTime? depart, String? planId});
WidgetStep widgetStepOf(Map<String, dynamic> j) => (
      title: j['title'] as String,
      location: j['location'] as String?,
      start: DateTime.parse(j['startAt'] as String),
      end: DateTime.parse(j['endAt'] as String),
      depart: j['departAt'] == null ? null : DateTime.parse(j['departAt'] as String),
      planId: j['planId'] as String?,
    );

/// Ce que le widget peut montrer. « discreet » est le choix d'origine : l'heure seulement.
const widgetDetails = [('discreet', 'L’heure seulement'), ('title', 'L’heure et le titre'), ('place', 'L’heure, le titre et le lieu')];

/// Contenu transmis à Android. Ce qui ne doit pas s'afficher n'y figure pas : le téléphone ne peut pas le montrer par erreur.
String nextStepPayload(List<WidgetStep> steps, {required String account, required String detail, required DateTime at}) => jsonEncode({
      'account': account,
      'at': at.millisecondsSinceEpoch,
      'items': [
        for (final s in steps)
          {
            if (detail != 'discreet') 'title': s.title,
            if (detail == 'place' && s.location != null) 'location': s.location,
            'start': s.start.millisecondsSinceEpoch,
            'end': s.end.millisecondsSinceEpoch,
            if (s.depart != null) 'depart': s.depart!.millisecondsSinceEpoch,
            'route': s.planId == null ? '/calendar' : '/plans/${s.planId}',
          },
      ],
    });

/// Compte de la session gardée sur ce téléphone, lu dans le jeton, même sans réseau. null : personne n'est connecté.
Future<String?> currentAccount(TokenStorage storage) async {
  try {
    final token = (await storage.read()).access;
    if (token == null) return null;
    final parts = token.split('.');
    // Mode essai : un jeton sans identité.
    if (parts.length != 3) return token;
    return (jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1])))) as Map)['sub'] as String?;
  } catch (_) {
    return null;
  }
}

class NextStepWidget {
  final Ref _ref;
  NextStepWidget(this._ref);

  /// Nombre de widgets posés sur l'écran d'accueil. 0 ailleurs que sur Android.
  Future<int> count() async {
    if (!_android) return 0;
    try {
      return await _channel.invokeMethod<int>('nextStepWidgets') ?? 0;
    } catch (_) {
      return 0;
    }
  }

  /// Relit les prochaines étapes et les transmet. Sans widget posé, rien n'est demandé au serveur ni gardé.
  /// Sans réseau, le widget garde son contenu et l'heure de sa dernière mise à jour.
  Future<void> sync() async {
    if (!_android) return;
    // Lus avant toute attente : une déconnexion entre-temps doit gagner.
    final repo = _ref.read(repositoryProvider), storage = _ref.read(tokenStorageProvider), cache = _ref.read(offlineCacheProvider);
    final session = cache.session;
    try {
      if (await count() == 0) return;
      final account = await currentAccount(storage);
      if (account == null) return;
      final beta = _ref.read(seuilProvider);
      final all = await repo.nextSteps();
      final steps = beta ? all.where((s) => s.planId != null).toList() : all;
      if (cache.session != session || await currentAccount(storage) != account) return;
      await _channel.invokeMethod<void>('setNextStep', nextStepPayload(steps, account: account, detail: _ref.read(settingsProvider).widgetDetail, at: DateTime.now()));
      // Déconnexion pendant l'envoi : elle a déjà effacé, on efface à nouveau.
      if (cache.session != session) await clearNextStep();
    } catch (_) {/* hors ligne */}
  }

  /// Demande à Android de proposer le widget. false : ce téléphone ne le permet pas depuis une application.
  Future<bool> pin() async {
    try {
      return await _channel.invokeMethod<bool>('pinNextStep') ?? false;
    } catch (_) {
      return false;
    }
  }
}

/// À la déconnexion : le widget redevient vide tout de suite, et le reste après un redémarrage.
Future<void> clearNextStep() async {
  if (!_android) return;
  try {
    await _channel.invokeMethod<void>('setNextStep', null);
  } catch (_) {/* aucun widget de ce type */}
}

final nextStepWidgetProvider = Provider<NextStepWidget>(NextStepWidget.new);
