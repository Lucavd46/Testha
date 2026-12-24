import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/core/settings/env_config.dart';

void main() {
  const dev = EnvPolicy(isProd: false, approvedHosts: {});
  const prod = EnvPolicy(isProd: true, approvedHosts: {'api.unlimited.example'});

  test('développement : http et https acceptés, réglage serveur disponible', () {
    expect(dev.allowsServerOverride, isTrue);
    expect(dev.check('http://192.168.1.20:3000'), isNull);
    expect(dev.check('https://api.unlimited.example'), isNull);
    expect(dev.check('ftp://x'), isNotNull);
    expect(dev.check('pas une url'), isNotNull);
  });

  test('production : HTTPS obligatoire, hôte approuvé, réglage serveur masqué', () {
    expect(prod.allowsServerOverride, isFalse);
    expect(prod.check('https://api.unlimited.example'), isNull);
    expect(prod.check('http://api.unlimited.example'), 'HTTPS obligatoire en production');
    expect(prod.check('https://evil.example'), 'Serveur non approuvé pour cette version de l’app');
    expect(prod.check('https://api.unlimited.example.evil.example'), isNotNull);
  });
}
