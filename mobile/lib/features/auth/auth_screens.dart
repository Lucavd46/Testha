import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/api_client.dart';
import '../../core/api/repository.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/settings/app_settings.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';

class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(child: Semantics(label: 'Virée, chargement', child: const _Logo(size: 40))),
      );
}

class _Logo extends StatelessWidget {
  final double size;
  const _Logo({this.size = 34});
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(label: 'Virée', excludeSemantics: true,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: size * 1.35,
          height: size * 1.35,
          decoration: BoxDecoration(
            color: p.primary,
            borderRadius: BorderRadius.circular(size * .43),
          ),
          child: Icon(Icons.near_me_rounded, color: p.onPrimary, size: size * .85),
        ),
        SizedBox(width: size * 0.35),
        Flexible(
          child: ShaderMask(
            shaderCallback: (r) => LinearGradient(colors: [p.primary, p.accent]).createShader(r),
            child: FittedBox(fit: BoxFit.scaleDown, child: Text('Virée', maxLines: 1, style: TextStyle(fontSize: size, fontWeight: FontWeight.w900, letterSpacing: -1.5, color: Colors.white))),
          ),
        ),
      ]),
    );
  }
}

/// Mise en page commune des écrans d'avant connexion.
class AuthScaffold extends StatelessWidget {
  final String title;
  final String subtitle;
  final List<Widget> children;
  const AuthScaffold({super.key, required this.title, required this.subtitle, required this.children});
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              padding: const EdgeInsets.all(Space.l),
              children: [
                const SizedBox(height: Space.l),
                const _Logo(),
                const SizedBox(height: Space.s),
                Text('Vos sorties, à votre rythme.', style: t.titleMedium?.copyWith(color: context.palette.muted)),
                const SizedBox(height: Space.xl),
                Semantics(header: true, child: Text(title, style: t.headlineMedium)),
                const SizedBox(height: Space.xs),
                Text(subtitle, style: t.bodyLarge?.copyWith(color: context.palette.muted)),
                const SizedBox(height: Space.l),
                ...children,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// État du serveur, vérifié à l'ouverture des écrans de connexion (et réveil d'un serveur en veille).
class ServerStatus extends ConsumerWidget {
  const ServerStatus({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(serverWarmupProvider);
    if (status.value != false) return const SizedBox.shrink();
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.m),
      child: Semantics(
        liveRegion: true,
        child: Container(
          padding: const EdgeInsets.all(Space.m),
          decoration: BoxDecoration(color: p.danger.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(12)),
          // Le bouton reste sur sa propre ligne, même à 200 % sur un petit écran.
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              ExcludeSemantics(child: Icon(Icons.cloud_off_rounded, color: p.danger)),
              const SizedBox(width: Space.s),
              const Expanded(child: Text('Serveur injoignable pour le moment. Vérifiez votre connexion Internet ou réessayez plus tard.')),
            ]),
            const SizedBox(height: Space.xs),
            TextButton(onPressed: () {
              ref.invalidate(serverWarmupProvider);
              ref.invalidate(authConfigProvider);
            }, child: const Text('Réessayer')),
          ]),
        ),
      ),
    );
  }
}

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});
  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  bool _obscure = true;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(authProvider.notifier).login(_email.text.trim(), _password.text);
    } catch (e) {
      if (mounted) setState(() => _error = ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AuthScaffold(
      title: 'Connexion',
      subtitle: 'Ravi de vous revoir.',
      children: [
        const ServerStatus(),
        TextField(
          controller: _email,
          keyboardType: TextInputType.emailAddress,
          autofillHints: const [AutofillHints.email],
          textInputAction: TextInputAction.next,
          decoration: const InputDecoration(labelText: 'Adresse e-mail'),
        ),
        const SizedBox(height: Space.m),
        TextField(
          controller: _password,
          obscureText: _obscure,
          autofillHints: const [AutofillHints.password],
          onSubmitted: _busy ? null : (_) => _submit(),
          decoration: InputDecoration(
            labelText: 'Mot de passe',
            suffixIcon: IconButton(
              tooltip: _obscure ? 'Afficher le mot de passe' : 'Masquer le mot de passe',
              icon: Icon(_obscure ? Icons.visibility_rounded : Icons.visibility_off_rounded),
              onPressed: () => setState(() => _obscure = !_obscure),
            ),
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: Space.m),
          Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: context.palette.danger, fontWeight: FontWeight.w600))),
        ],
        const SizedBox(height: Space.l),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: _busy ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)) : const Text('Se connecter'),
        ),
        const SizedBox(height: Space.s),
        OutlinedButton(onPressed: _busy ? null : () => context.go('/register'), child: const Text('Créer un compte')),
        const SizedBox(height: Space.s),
        TextButton(onPressed: _busy ? null : () => context.push('/forgot-password'), child: const Text('Mot de passe oublié')),
        TextButton(onPressed: _busy ? null : () => context.push('/welcome'), child: const Text('Découvrir Virée')),
        const SizedBox(height: Space.l),
        if (EnvPolicy.current.allowsServerOverride) ...[
          OutlinedButton.icon(
            icon: const Icon(Icons.science_rounded),
            label: const Text('Essayer sans compte'),
            onPressed: _busy ? null : () => ref.read(authProvider.notifier).startDemo(),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Space.s),
            child: Text('Fonctionne sans serveur ni connexion, avec des données fictives. Rien n’est enregistré.', style: TextStyle(color: context.palette.muted)),
          ),
          const _ServerSetting(),
        ],
      ],
    );
  }
}

/// Réglage de l'adresse du serveur, utile pour tester l'APK sur un réseau local.
class _ServerSetting extends ConsumerWidget {
  const _ServerSetting();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final url = ref.watch(settingsProvider.select((s) => s.apiUrl));
    return TextButton.icon(
      icon: const Icon(Icons.dns_rounded),
      label: Text('Serveur : $url'),
      onPressed: () async {
        final c = TextEditingController(text: url);
        final v = await showDialog<String>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Adresse du serveur'),
            content: TextField(controller: c, keyboardType: TextInputType.url, decoration: const InputDecoration(labelText: 'URL, ex. http://192.168.1.20:3000')),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
              FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Enregistrer')),
            ],
          ),
        );
        if (!context.mounted) return;
        if (v != null && v.isNotEmpty) {
          final refusal = EnvPolicy.current.check(v);
          if (refusal != null) {
            if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(refusal)));
            return;
          }
          final s = ref.read(settingsProvider);
          await ref.read(settingsProvider.notifier).update(s.copyWith(apiUrl: v.replaceAll(RegExp(r'/+$'), '')));
        }
      },
    );
  }
}

class RegisterScreen extends ConsumerStatefulWidget {
  const RegisterScreen({super.key});
  @override
  ConsumerState<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends ConsumerState<RegisterScreen> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _invite = TextEditingController();
  bool _accept = false;
  /// Seuil d'âge déclaré, ou null : si le serveur change de seuil, la case se décoche d'elle-même.
  int? _age;
  bool _busy = false;
  bool _obscure = true;
  String? _error;
  Map<String, String> _fields = {};

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    _invite.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final minAge = ref.read(authConfigProvider).value?.minAge ?? 15;
    if (!_accept || _age != minAge) {
      setState(() => _error = !_accept ? 'Lisez « Vos données », puis cochez la première case pour continuer.' : 'Cochez la case sur votre âge pour continuer.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _fields = {};
    });
    try {
      // La redirection vers l'onboarding est gérée par le routeur.
      await ref.read(authProvider.notifier).register(
        email: _email.text.trim(),
        password: _password.text,
        displayName: _name.text.trim(),
        minAge: minAge,
        privacyVersion: ref.read(privacyTextProvider).value?.version,
        inviteCode: _invite.text,
      );
    } catch (e) {
      if (!mounted) return;
      final ex = ApiException.from(e);
      setState(() {
        _error = ex.message;
        _fields = {...ex.fields, if (ex.code == 'invite_required' || ex.code == 'invite_invalid') 'inviteCode': ex.message};
        // Le texte a changé : ce qui a été lu n'est plus à jour.
        if (ex.code == 'privacy_changed') _accept = false;
        if (ex.code == 'min_age_required') _age = null;
      });
      // Réglage modifié entre-temps : code exigé, âge minimal ou nouveau texte.
      if (ex.code == 'invite_required' || ex.code == 'min_age_required') ref.invalidate(authConfigProvider);
      if (ex.code == 'privacy_changed') ref.invalidate(privacyTextProvider);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    // Champ affiché si le serveur l'exige, ou si sa réponse est inconnue (hors ligne) : il reste facultatif.
    final config = ref.watch(authConfigProvider).value;
    final inviteRequired = config?.inviteRequired;
    final minAge = config?.minAge ?? 15;
    // Gardé chargé : la version lue part avec l'inscription.
    ref.watch(privacyTextProvider);
    return AuthScaffold(
      title: 'Créer un compte',
      subtitle: 'Aucune information médicale ne vous sera demandée.',
      children: [
        const ServerStatus(),
        if (inviteRequired != false) ...[
          TextField(
            controller: _invite,
            enabled: !_busy,
            textInputAction: TextInputAction.next,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: inviteRequired == true ? 'Code d’invitation' : 'Code d’invitation (si vous en avez un)',
              helperText: 'Reçu avec votre invitation à la bêta privée',
              helperMaxLines: 5,
              errorText: _fields['inviteCode'],
              errorMaxLines: 6,
            ),
          ),
          const SizedBox(height: Space.m),
        ],
        TextField(
          controller: _name,
          enabled: !_busy,
          autofillHints: const [AutofillHints.nickname],
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(labelText: 'Prénom ou pseudo', errorText: _fields['displayName'], errorMaxLines: 6),
        ),
        const SizedBox(height: Space.m),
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
          controller: _password,
          enabled: !_busy,
          obscureText: _obscure,
          autocorrect: false,
          enableSuggestions: false,
          autofillHints: const [AutofillHints.newPassword],
          textInputAction: TextInputAction.done,
          decoration: InputDecoration(
            labelText: 'Mot de passe',
            helperText: '10 caractères minimum, avec au moins une lettre et un chiffre',
            helperMaxLines: 6,
            errorText: _fields['password'],
            errorMaxLines: 6,
            suffixIcon: IconButton(
              tooltip: _obscure ? 'Afficher le mot de passe' : 'Masquer le mot de passe',
              icon: Icon(_obscure ? Icons.visibility_rounded : Icons.visibility_off_rounded),
              onPressed: _busy ? null : () => setState(() => _obscure = !_obscure),
            ),
          ),
        ),
        const SizedBox(height: Space.m),
        OutlinedButton.icon(
          onPressed: _busy ? null : () => context.push('/your-data'),
          icon: const Icon(Icons.shield_rounded),
          label: const Text('Lire « Vos données »'),
        ),
        const SizedBox(height: Space.s),
        CheckboxListTile(
          key: const Key('accept-privacy'),
          value: _accept,
          onChanged: _busy ? null : (v) => setState(() => _accept = v ?? false),
          controlAffinity: ListTileControlAffinity.leading,
          contentPadding: EdgeInsets.zero,
          title: const Text('J’ai lu « Vos données »'),
          subtitle: const Text('Ce que l’application utilise, pourquoi, et vos droits.'),
        ),
        CheckboxListTile(
          key: const Key('confirm-age'),
          value: _age == minAge,
          onChanged: _busy ? null : (v) => setState(() => _age = v == true ? minAge : null),
          controlAffinity: ListTileControlAffinity.leading,
          contentPadding: EdgeInsets.zero,
          title: Text('J’ai au moins $minAge ans'),
          subtitle: const Text('Votre âge n’est pas demandé ni enregistré.'),
        ),
        if (_error != null) Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: p.danger, fontWeight: FontWeight.w600))),
        const SizedBox(height: Space.l),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: _busy ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)) : const Text('Créer mon compte'),
        ),
        const SizedBox(height: Space.s),
        TextButton(onPressed: _busy ? null : () => context.go('/login'), child: const Text('J’ai déjà un compte')),
        if (!_busy && EnvPolicy.current.allowsServerOverride) const _ServerSetting(),
      ],
    );
  }
}
