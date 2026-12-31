import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/api_client.dart';
import '../../core/api/phrases.dart';
import '../../core/api/repository.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/offline/offline_cache.dart';

/// Où en est la sauvegarde. `local` : seulement sur ce téléphone.
enum PhraseSync { saved, pending, local }

typedef PhrasesView = ({PhraseBoard board, PhraseSync sync});

/// Le téléphone d'abord : tout se lit et se modifie sans réseau. La sauvegarde suit quand elle peut.
class PhrasesController extends AsyncNotifier<PhrasesView> {
  static const _key = 'phrases';
  int _version = 0;
  /// Modifiée ici depuis la dernière sauvegarde.
  bool _dirty = false;
  Future<void>? _syncing;
  OfflineCache get _cache => ref.read(offlineCacheProvider);

  @override
  Future<PhrasesView> build() async {
    // Autre compte ou déconnexion : la copie est effacée, on repart de zéro.
    ref.watch(authProvider.select((a) => a.status));
    final c = (await ref.watch(offlineCacheProvider).get(_key))?.json as Map?;
    _version = c?['version'] as int? ?? 0;
    _dirty = c?['dirty'] as bool? ?? false;
    final board = c?['board'] == null ? PhraseBoard.starter : PhraseBoard.fromJson((c!['board'] as Map).cast());
    unawaited(Future(sync));
    return (board: board, sync: _dirty ? PhraseSync.pending : _version == 0 ? PhraseSync.local : PhraseSync.saved);
  }

  Future<void> _keep(PhraseBoard b, int session) => _cache.put(_key, {'version': _version, 'dirty': _dirty, 'board': b.toJson()}, session: session);

  Future<void> change(PhraseBoard b) async {
    _dirty = true;
    state = AsyncData((board: b, sync: PhraseSync.pending));
    await _keep(b, _cache.session);
    unawaited(sync());
  }

  /// Une à la fois : deux envois croisés se rendraient l'un l'autre périmés.
  Future<void> sync() => _syncing ??= _sync().whenComplete(() => _syncing = null);

  Future<void> _sync() async {
    final repo = ref.read(repositoryProvider), session = _cache.session;
    var again = 2;
    while (again-- > 0 && ref.mounted) {
      final sent = state.value?.board;
      if (sent == null) return;
      try {
        final r = _dirty ? await repo.savePhrases(_version, sent) : await repo.phrases();
        if (!ref.mounted) return;
        // Modifiée pendant l'envoi : on garde l'écran et on renvoie.
        if (!identical(state.value?.board, sent)) {
          _version = r.version;
          again++;
          continue;
        }
        if (!_dirty && (r.board == null || r.version == _version)) return;
        _version = r.version;
        _dirty = false;
        final board = r.board ?? sent;
        state = AsyncData((board: board, sync: PhraseSync.saved));
        return await _keep(board, session);
      } catch (e) {
        if (!ref.mounted) return;
        final err = ApiException.from(e);
        if (err.code == 'phrases_changed' && err.details.isNotEmpty) {
          // Les deux listes sont réunies : mieux vaut une phrase en trop qu'une phrase perdue.
          final theirs = savedPhrases(err.details);
          _version = theirs.version;
          final here = {for (final p in sent.phrases) p.id};
          final board = sent.copyWith(phrases: [...sent.phrases, for (final p in theirs.board?.phrases ?? const <Phrase>[]) if (!here.contains(p.id)) p].take(40).toList());
          state = AsyncData((board: board, sync: PhraseSync.pending));
          await _keep(board, session);
          continue;
        }
        // Sans accord sur les besoins, rien ne part : la copie du téléphone suffit.
        if (_dirty) state = AsyncData((board: sent, sync: err.code == 'needs_consent_required' ? PhraseSync.local : PhraseSync.pending));
        return;
      }
    }
  }
}

final phrasesProvider = AsyncNotifierProvider<PhrasesController, PhrasesView>(PhrasesController.new);
