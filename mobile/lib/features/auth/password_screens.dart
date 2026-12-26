import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/api_client.dart';
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import 'auth_screens.dart';

/// Champ de mot de passe avec bouton pour l'afficher.
class PasswordField extends StatefulWidget {
  const PasswordField({super.key, required this.controller, required this.label, this.error, this.isNew = false, this.enabled = true, this.onSubmitted});
  final TextEditingController controller;
  final String label;
  final String? error;
  /// Nouveau mot de passe : la règle est rappelée sous le champ.
  final bool isNew;
  final bool enabled;
  final VoidCallback? onSubmitted;
  @override
  State<PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<PasswordField> {
  bool _obscure = true;

  @override
  Widget build(BuildContext context) => TextField(
        controller: widget.controller,
        enabled: widget.enabled,
        obscureText: _obscure,
        autocorrect: false,
        enableSuggestions: false,
        autofillHints: [widget.isNew ? AutofillHints.newPassword : AutofillHints.password],
        textInputAction: widget.onSubmitted == null ? TextInputAction.next : TextInputAction.done,
        onSubmitted: widget.onSubmitted == null ? null : (_) => widget.onSubmitted!(),
        decoration: InputDecoration(
          labelText: widget.label,
          helperText: widget.isNew ? '10 caractères minimum, avec au moins une lettre et un chiffre' : null,
          helperMaxLines: 6,
          errorText: widget.error,
          errorMaxLines: 6,
          suffixIcon: IconButton(
            // Deux champs sur le même écran : chaque bouton dit lequel il concerne.
            tooltip: '${_obscure ? 'Afficher' : 'Masquer'} : ${widget.label.toLowerCase()}',
            icon: Icon(_obscure ? Icons.visibility_rounded : Icons.visibility_off_rounded),
            onPressed: () => setState(() => _obscure = !_obscure),
          ),
        ),
      );
}

/// Mot de passe oublié, sans e-mail : le code est donné de vive voix ou par message par la personne qui a invité.
class ForgotPasswordScreen extends ConsumerStatefulWidget {
  const ForgotPasswordScreen({super.key});
  @override
  ConsumerState<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends ConsumerState<ForgotPasswordScreen> {
  final _email = TextEditingController(), _code = TextEditingController(), _password = TextEditingController();
  bool _busy = false;
  String? _error;
  Map<String, String> _fields = {};

  @override
  void dispose() {
    _email.dispose();
    _code.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (_email.text.trim().isEmpty || _code.text.trim().isEmpty || _password.text.isEmpty) {
      setState(() => _error = 'Remplissez les trois champs.');
      return;
    }
    setState(() => (_busy = true, _error = null, _fields = {}));
    try {
      await ref.read(repositoryProvider).resetPassword(email: _email.text.trim(), code: _code.text.trim(), newPassword: _password.text);
      if (!mounted) return;
      showMessage(context, 'Mot de passe changé. Connectez-vous avec le nouveau.');
      context.go('/login');
    } catch (e) {
      final ex = ApiException.from(e);
      if (mounted) setState(() => (_error = ex.message, _fields = ex.fields));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return AuthScaffold(
      title: 'Mot de passe oublié',
      subtitle: 'Un code vous permet d’en choisir un nouveau.',
      children: [
        GlassCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Comment avoir un code ?', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: Space.s),
            const Text('Demandez-le à la personne qui vous a envoyé votre invitation. Aucun e-mail n’est envoyé par l’application.'),
            const SizedBox(height: Space.s),
            const Text('Le code marche une seule fois, pendant 30 minutes. Ne donnez votre mot de passe à personne, pas même à elle.'),
          ]),
        ),
        const SizedBox(height: Space.l),
        TextField(
          controller: _email,
          enabled: !_busy,
          keyboardType: TextInputType.emailAddress,
          autofillHints: const [AutofillHints.email],
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(labelText: 'Adresse e-mail', errorText: _fields['email'], errorMaxLines: 6),
        ),
        const SizedBox(height: Space.m),
        TextField(
          controller: _code,
          enabled: !_busy,
          autocorrect: false,
          enableSuggestions: false,
          textCapitalization: TextCapitalization.characters,
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(labelText: 'Code reçu', helperText: 'Majuscules, espaces et tirets : peu importe', helperMaxLines: 5, errorText: _fields['code'], errorMaxLines: 6),
        ),
        const SizedBox(height: Space.m),
        PasswordField(controller: _password, enabled: !_busy, label: 'Nouveau mot de passe', isNew: true, error: _fields['newPassword'], onSubmitted: _submit),
        const SizedBox(height: Space.m),
        if (_error != null) Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: p.danger, fontWeight: FontWeight.w600))),
        const SizedBox(height: Space.s),
        FilledButton(onPressed: _busy ? null : _submit, child: Text(_busy ? 'Un instant…' : 'Changer mon mot de passe')),
        const SizedBox(height: Space.s),
        Text('Vous serez déconnecté de tous vos appareils.', style: TextStyle(color: p.muted)),
        const SizedBox(height: Space.s),
        TextButton(onPressed: _busy ? null : () => context.go('/login'), child: const Text('Retour à la connexion')),
      ],
    );
  }
}

/// Changer son mot de passe en étant connecté : l'ancien est exigé, les autres appareils sont déconnectés.
class ChangePasswordScreen extends ConsumerStatefulWidget {
  const ChangePasswordScreen({super.key});
  @override
  ConsumerState<ChangePasswordScreen> createState() => _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends ConsumerState<ChangePasswordScreen> {
  final _current = TextEditingController(), _next = TextEditingController();
  bool _busy = false;
  String? _error;
  Map<String, String> _fields = {};

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (_current.text.isEmpty || _next.text.isEmpty) {
      setState(() => _error = 'Remplissez les deux champs.');
      return;
    }
    setState(() => (_busy = true, _error = null, _fields = {}));
    try {
      await ref.read(repositoryProvider).changePassword(currentPassword: _current.text, newPassword: _next.text);
      ref.invalidate(sessionsProvider);
      if (!mounted) return;
      showMessage(context, 'Mot de passe changé. Vos autres appareils sont déconnectés.');
      context.pop();
    } catch (e) {
      final ex = ApiException.from(e);
      if (mounted) setState(() => (_error = ex.message, _fields = ex.fields));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Mot de passe')),
        bottomNavigationBar: SafeArea(
          child: Padding(padding: const EdgeInsets.all(Space.m), child: FilledButton(onPressed: _busy ? null : _submit, child: Text(_busy ? 'Un instant…' : 'Changer mon mot de passe'))),
        ),
        body: ListView(padding: const EdgeInsets.all(Space.m), children: [
          Text('Cet appareil reste connecté. Tous les autres seront déconnectés.', style: TextStyle(color: context.palette.muted)),
          const SizedBox(height: Space.l),
          PasswordField(controller: _current, enabled: !_busy, label: 'Mot de passe actuel', error: _fields['currentPassword']),
          const SizedBox(height: Space.m),
          PasswordField(controller: _next, enabled: !_busy, label: 'Nouveau mot de passe', isNew: true, error: _fields['newPassword'], onSubmitted: _submit),
          const SizedBox(height: Space.m),
          if (_error != null) Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: context.palette.danger, fontWeight: FontWeight.w600))),
        ]),
      );
}
