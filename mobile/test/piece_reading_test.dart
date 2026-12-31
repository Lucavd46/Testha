import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/features/admin/piece_reading.dart';

/// Textes inventés.
void main() {
  Reading r(String t, [String f = 'scan.pdf']) => readPiece(t, f);
  test('classement proposé : texte d’abord, nom du fichier ensuite, rien sinon', () {
    expect(r('CERTIFICAT MÉDICAL à joindre à la demande').category, 'medical');
    expect(r('', 'Carte_identite-recto.jpg').category, null);
    expect(r('', 'carte_d_identite.jpg').category, 'identity');
    expect(r('Relevé d’identité bancaire').category, 'bank');
    expect(r('Accusé de réception de votre certificat médical').category, 'proof');
    expect(r('Bonjour').category, null);
  });
  test('date claire proposée ; date ambiguë : deux lectures, aucune choisie', () {
    final a = r('Carte nationale d’identité. Né le 05/06/1980. Délivrée le 14 mars 2024. Valable jusqu’au 13/03/2034');
    expect((sureDate(a, DateRole.issued), sureDate(a, DateRole.until), a.dates.length), ('2024-03-14', '2034-03-13', 2));
    final b = r('Valable jusqu’au 03/04/2027');
    expect(b.dates.single.options, ['2027-04-03', '2027-03-04']);
    expect(sureDate(b, DateRole.until), null);
    expect(sureDate(r('expire le 25/12/27'), DateRole.until), null);
    expect(r('expire le 25/12/27').dates.single.options, ['2027-12-25']);
    expect(sureDate(r('expire le 04.04.2027'), DateRole.until), '2027-04-04');
  });
  test('deux dates pour le même rôle, dates impossibles ou sans rôle', () {
    expect(sureDate(r('Valable jusqu’au 25/12/2027. Fin de validité 26/12/2027'), DateRole.until), null);
    expect(r('valable jusqu’au 31/02/2027 ou 45/13/2027').dates, isEmpty);
    expect(r('Facture du 14/05/2027, réf 12/05/20278').dates, isEmpty);
    expect(r('Fait à Nancy, le 1er août 2027').dates.single.options, ['2027-08-01']);
  });
}
