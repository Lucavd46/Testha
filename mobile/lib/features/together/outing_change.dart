import 'package:flutter/material.dart';
import '../../core/api/repository.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import 'outing_form.dart' show pickTogetherDateTime;
import 'widgets.dart';

/// Ce qui change dans une sortie de groupe, ou nul. Le lieu se change depuis sa carte d'accessibilité.
Future<Map<String, dynamic>?> askOutingChange(BuildContext context, TogetherGroupOuting o) =>
    showAppSheet<Map<String, dynamic>>(context, title: 'Changer la sortie', form: true, builder: (_) => _ChangeForm(o));

class _ChangeForm extends StatefulWidget {
  final TogetherGroupOuting outing;
  const _ChangeForm(this.outing);
  @override
  State<_ChangeForm> createState() => _ChangeFormState();
}

class _ChangeFormState extends State<_ChangeForm> {
  late DateTime _start = widget.outing.startAt;
  late final _point = TextEditingController(text: widget.outing.meetingPoint ?? '');

  @override
  void dispose() {
    _point.dispose();
    super.dispose();
  }

  Map<String, dynamic> get _change => {
        if (_start != widget.outing.startAt) 'startAt': _start.toUtc().toIso8601String(),
        if (_point.text.trim() != (widget.outing.meetingPoint ?? '')) 'meetingPoint': _point.text.trim().isEmpty ? null : _point.text.trim(),
      };

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(togetherDate(_start), style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: Space.s),
        OutlinedButton.icon(
          onPressed: () async {
            final d = await pickTogetherDateTime(context, initial: _start);
            if (d != null && mounted) setState(() => _start = d);
          },
          icon: const Icon(Icons.event_rounded), label: const Text('Choisir une autre date'),
        ),
        const SizedBox(height: Space.m),
        TextField(controller: _point, maxLength: 120, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Rendez-vous public')),
        const Text('Les personnes qui avaient dit oui devront répondre à nouveau. Leur ancien oui ne compte plus.'),
        const SizedBox(height: Space.m),
        PrimaryAction(key: const Key('save-change'), label: 'Prévenir et modifier', onPressed: _change.isEmpty ? null : () => Navigator.pop(context, _change)),
      ]);
}
