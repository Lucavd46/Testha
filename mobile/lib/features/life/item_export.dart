import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../core/api/api_client.dart';
import '../../core/api/repository.dart';
import '../../core/export/export_file.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../rooms/room_sheets.dart' show SheetSaveBar, SheetSaving;

/// Texte exact qui partira vers l'autre agenda, calculé par le serveur.
typedef ItemExport = ({String title, String? location, DateTime start, DateTime end, String timeZone, bool neutral, String ics});
ItemExport itemExportOf(Map<String, dynamic> j) => (
      title: j['title'] as String, location: j['location'] as String?, start: DateTime.parse(j['startAt'] as String).toLocal(), end: DateTime.parse(j['endAt'] as String).toLocal(),
      timeZone: j['timeZone'] as String, neutral: j['neutral'] as bool, ics: j['ics'] as String,
    );

Future<void> showItemExport(BuildContext context, {required String id, required DateTime startAt}) =>
    showAppSheet<void>(context, title: 'Copier dans un autre agenda', form: true, builder: (_) => _ItemExportSheet(id: id, startAt: startAt));

/// Copie ponctuelle d'un seul élément : aperçu d'abord, puis la feuille de partage d'Android. Aucun accès à l'agenda du téléphone.
class _ItemExportSheet extends ConsumerStatefulWidget {
  final String id;
  final DateTime startAt;
  const _ItemExportSheet({required this.id, required this.startAt});
  @override
  ConsumerState<_ItemExportSheet> createState() => _ItemExportSheetState();
}

class _ItemExportSheetState extends ConsumerState<_ItemExportSheet> with SheetSaving {
  String _detail = 'title';
  ItemExport? _view;
  /// Seule la dernière demande compte : une réponse lente ne remplace pas un choix plus récent.
  int _asked = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final n = ++_asked;
    setState(() {
      _view = null;
      error = null;
    });
    try {
      final v = await ref.read(repositoryProvider).exportItem(widget.id, widget.startAt, _detail);
      if (mounted && n == _asked) setState(() => _view = v);
    } catch (e) {
      if (mounted && n == _asked) setState(() => error = ApiException.from(e).message);
    }
  }

  Future<String?> _share(ItemExport v) async {
    try {
      await shareTextFile(ref.read(fileSharerProvider), name: 'unlimited-evenement.ics', mimeType: 'text/calendar', text: v.ics);
      return null;
    } catch (_) {
      return 'Le partage ne s’est pas ouvert. Rien n’a été copié.';
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette, v = _view, day = DateFormat('EEEE d MMMM', 'fr_FR');
    String hour(DateTime d) => DateFormat("HH 'h' mm").format(d);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SegmentChoice<String>(options: const [('busy', 'Occupé'), ('title', 'Titre'), ('place', 'Titre et lieu')], selected: _detail, onChanged: (d) {
        _detail = d;
        _load();
      }),
      const SizedBox(height: Space.m),
      if (v != null) ...[
        Text('L’autre agenda montrera', style: TextStyle(color: p.muted)),
        const SizedBox(height: Space.xs),
        GlassCard(
          key: const Key('export-preview'),
          child: MergeSemantics(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(v.title, style: const TextStyle(fontWeight: FontWeight.w700)),
              Text('${toBeginningOfSentenceCase(day.format(v.start))}, ${hour(v.start)} à ${hour(v.end)}${DateUtils.isSameDay(v.start, v.end) ? '' : ', ${day.format(v.end)}'}'),
              if (v.location != null) Text(v.location!),
              Text('Heures de votre téléphone. Fuseau du planning : ${v.timeZone}.', style: TextStyle(color: p.muted)),
            ]),
          ),
        ),
        if (v.neutral) const Padding(padding: EdgeInsets.only(top: Space.s), child: Text('Un soin ou une aide sort sous le nom « Rendez-vous ».')),
      ] else if (error == null)
        const Center(child: Padding(padding: EdgeInsets.all(Space.m), child: CircularProgressIndicator(semanticsLabel: 'Préparation de l’aperçu'))),
      const SizedBox(height: Space.s),
      Text('Vos notes et le nom des personnes ne sont jamais copiés. C’est une copie faite une fois : si l’heure change ou si vous annulez ici, l’autre agenda ne le saura pas. Refaites alors la copie, ou supprimez-la là-bas.', style: TextStyle(color: p.muted)),
      if (v != null) SheetSaveBar(error: error, busy: busy, label: 'Choisir l’agenda', onSave: () => run(() => _share(v)))
      else if (error != null) ...[
        const SizedBox(height: Space.s),
        Semantics(liveRegion: true, child: Text(error!, key: const Key('sheet-error'), style: TextStyle(color: p.danger, fontWeight: FontWeight.w700))),
        TextButton(onPressed: _load, child: const Text('Réessayer')),
      ],
    ]);
  }
}
