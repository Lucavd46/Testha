import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

/// Une seule position, demandée par un appui. Rien n'est suivi, gardé ni envoyé au serveur.
typedef Fix = ({double lat, double lon, double accuracyM, DateTime at});
enum NoFix { off, denied, forever, timeout }

abstract class Locator {
  /// Rend une position, ou la raison de son absence.
  Future<(Fix?, NoFix?)> once();
}

class DeviceLocator implements Locator {
  @override
  Future<(Fix?, NoFix?)> once() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return (null, NoFix.off);
      var p = await Geolocator.checkPermission();
      if (p == LocationPermission.denied) p = await Geolocator.requestPermission();
      if (p == LocationPermission.deniedForever) return (null, NoFix.forever);
      if (p == LocationPermission.denied) return (null, NoFix.denied);
      final x = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 15)));
      return ((lat: x.latitude, lon: x.longitude, accuracyM: x.accuracy, at: x.timestamp.toLocal()), null);
    } on TimeoutException {
      return (null, NoFix.timeout);
    } on LocationServiceDisabledException {
      return (null, NoFix.off);
    } catch (_) {
      return (null, NoFix.timeout);
    }
  }
}

final locatorProvider = Provider<Locator>((ref) => DeviceLocator());
