import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../core/api/api_client.dart';
import '../../core/api/field_reports.dart';
import '../../core/api/repository.dart';
import '../../design/labels.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';

const reportZoneLabels = {'ENTRANCE': 'Entrée', 'INSIDE': 'Intérieur', 'TOILET': 'Toilettes', 'PARKING': 'Stationnement', 'SURROUNDINGS': 'Abords'};
String reportRoute(String placeId, String name, {String? day}) => Uri(path: '/places/$placeId/signaler', queryParameters: {'nom': name, 'jour': ?day}).toString();
String _iso(DateTime d) => DateFormat('yyyy-MM-dd').format(d);
String observedLabel(String day) {
  final d = DateTime.parse(day), n = DateTime.now();
  final diff = DateTime.utc(n.year, n.month, n.day).difference(DateTime.utc(d.year, d.month, d.day)).inDays;
  return switch (diff) { 0 => 'aujourd’hui', 1 => 'hier', _ => 'le ${DateFormat('d MMMM', 'fr_FR').format(d)}' };
}

/// « Signaler une information » : on remplit, on relit exactement ce qui sera publié, puis on publie. Ou pas.
class ReportInfoScreen extends ConsumerStatefulWidget {
  final String placeId, name;
  final String? day;
  const ReportInfoScreen({super.key, required this.placeId, required this.name, this.day});
  @override
  ConsumerState<ReportInfoScreen> createState() => _ReportInfoScreenState();
}

class _ReportInfoScreenState extends ConsumerState<ReportInfoScreen> {
  String? _type, _zone;
  late String _day = widget.day ?? _iso(DateTime.now());
  bool _temporary = true;
  final _text = TextEditingController();
  ReportPreview? _preview;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // Une sortie trop ancienne ne date pas une observation : on repart d'aujourd'hui.
    final d = DateTime.tryParse(_day);
    if (d == null || DateTime.now().difference(d).inDays > 29 || d.isAfter(DateTime.now())) _day = _iso(DateTime.now());
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Map<String, dynamic> get _body => {'type': _type, 'zone': _zone, 'observedOn': _day, 'temporary': _temporary, 'description': _text.text.trim().isEmpty ? null : _text.text.trim()};

  Future<void> _go(Future<void> Function(Repository r) f) async {
    if (_busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await f(ref.read(repositoryProvider));
    } catch (e) {
      if (mounted) setState(() => _error = ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _publish() => _go((r) async {
        await r.reportPlace(widget.placeId, _body);
        if (!mounted) return;
        ref.invalidate(placeDetailProvider(widget.placeId));
        showDone(context, 'Merci. Vous pouvez le retirer à tout moment dans « Mes signalements ».');
        context.canPop() ? context.pop(true) : context.go('/places/${widget.placeId}');
      });

  Future<void> _pickDay() async {
    final now = DateTime.now();
    final d = await showDatePicker(context: context, initialDate: DateTime.parse(_day), firstDate: now.subtract(const Duration(days: 29)), lastDate: now, helpText: 'Jour où vous l’avez vu');
    if (d != null && mounted) setState(() => _day = _iso(d));
  }

  @override
  Widget build(BuildContext context) {
    final v = _preview;
    return PopScope(
      // « Retour » depuis l'aperçu ramène au formulaire, avec les réponses.
      canPop: v == null,
      onPopInvokedWithResult: (did, _) {
        if (!did && v != null && !_busy) setState(() => _preview = null);
      },
      child: Scaffold(
        appBar: AppBar(title: BarTitle(v == null ? 'Signaler' : 'Relire')),
        bottomNavigationBar: BottomActionBar(children: [
          if (v == null)
            PrimaryAction(key: const Key('preview-report'), icon: Icons.visibility_rounded, label: 'Relire avant de publier', busy: _busy, onPressed: _type == null ? null : () => _go((r) async {
              final p = await r.previewReport(widget.placeId, _body);
              if (mounted) setState(() => _preview = p);
            }))
          else ...[
            PrimaryAction(key: const Key('publish-report'), icon: Icons.campaign_rounded, label: 'Publier', busy: _busy, onPressed: _publish),
            OutlinedButton(key: const Key('dont-publish'), onPressed: _busy ? null : _refuse, child: const Text('Ne pas publier')),
          ],
        ]),
        body: ListView(key: ValueKey(v == null), padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.xl), children: [
          Semantics(header: true, child: Text(widget.name, style: Theme.of(context).textTheme.headlineSmall)),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: Space.s), child: Semantics(liveRegion: true, child: Text(_error!, key: const Key('report-error'), style: TextStyle(color: context.palette.danger, fontWeight: FontWeight.w600)))),
          ...v == null ? _form() : _review(v),
        ]),
      ),
    );
  }

  void _refuse() {
    showMessage(context, 'Rien n’a été publié.');
    context.canPop() ? context.pop(false) : context.go('/places/${widget.placeId}');
  }

  Widget _choices(Map<String, String> labels, String prefix, String? value, ValueChanged<String?> onChanged) => Wrap(spacing: Space.s, runSpacing: Space.s, children: [
        for (final e in labels.entries) ChoiceChip(key: Key('$prefix-${e.key}'), label: Text(e.value), selected: value == e.key, onSelected: (v) => setState(() => onChanged(v ? e.key : null))),
      ]);

  List<Widget> _form() => [
        const SectionHeader('Quel problème ?'),
        _choices(reportTypeLabels, 'type', _type, (v) => _type = v),
        const SectionHeader('Où, dans ce lieu ? (facultatif)'),
        _choices(reportZoneLabels, 'zone', _zone, (v) => _zone = v),
        const SectionHeader('Quand l’avez-vous vu ?'),
        ListRow(key: const Key('observed-on'), onTap: _pickDay, child: Row(children: [
          Icon(Icons.event_rounded, color: context.palette.primary),
          const SizedBox(width: Space.m),
          Expanded(child: Text(toBeginningOfSentenceCase(observedLabel(_day)))),
          const Icon(Icons.edit_rounded, size: 20),
        ])),
        SwitchListTile(key: const Key('temporary'), contentPadding: EdgeInsets.zero, title: const Text('C’est temporaire'), subtitle: const Text('Une panne ou des travaux. L’information disparaît ensuite toute seule.'), value: _temporary, onChanged: (v) => setState(() => _temporary = v)),
        const SizedBox(height: Space.s),
        const Text('Des précisions, si vous voulez : parlez du lieu, pas de vous. Vous relirez tout avant de publier.'),
        const SizedBox(height: Space.s),
        TextField(key: const Key('report-text'), controller: _text, minLines: 2, maxLines: 5, maxLength: 1000, decoration: const InputDecoration(labelText: 'Précisions')),
      ];

  List<Widget> _review(ReportPreview v) {
    final p = context.palette;
    Widget line(String label, String value) => Padding(padding: const EdgeInsets.only(bottom: Space.xs), child: MergeSemantics(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(label, style: TextStyle(color: p.muted)), Text(value, style: const TextStyle(fontWeight: FontWeight.w600))])));
    return [
      const SectionHeader('Ce que les autres verront'),
      GlassCard(key: const Key('report-preview'), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        line('Problème', [reportTypeLabels[v.type] ?? v.type, if (v.zone != null) reportZoneLabels[v.zone]!].join(', ')),
        line('Vu', observedLabel(v.observedOn)),
        line('Visible jusqu’au', DateFormat('d MMMM yyyy', 'fr_FR').format(v.expiresAt)),
        if (v.description != null) line('Votre texte', '« ${v.description} »'),
      ])),
      if (v.removed.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: Space.s),
          child: GlassCard(key: const Key('removed'), tint: p.primary.withValues(alpha: 0.08), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.shield_rounded, color: p.primary), const SizedBox(width: Space.s),
            Expanded(child: Text('Retiré pour vous protéger : ${v.removed.join(', ')}.')),
          ])),
        ),
      const SizedBox(height: Space.m),
      Text('Tout de suite : ${v.visibleNow[0].toLowerCase()}${v.visibleNow.substring(1)}'),
      if (v.visibleLater != null) Text('Plus tard : ${v.visibleLater![0].toLowerCase()}${v.visibleLater!.substring(1)}'),
      const SizedBox(height: Space.s),
      Text('Un seul témoignage reste « à vérifier ». Si une autre personne dit le contraire, les deux avis sont montrés.', style: TextStyle(color: p.muted)),
      TextButton.icon(key: const Key('edit-report'), onPressed: _busy ? null : () => setState(() => _preview = null), icon: const Icon(Icons.edit_rounded), label: const Text('Modifier')),
    ];
  }
}
