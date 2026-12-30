import 'package:flutter/material.dart';
import 'theme.dart';
import 'tokens.dart';

const coral = Color(0xFFFF805F);
const ink = Color(0xFF10213D);

/// Le décor reste sous le texte et ne représente aucun lieu réel.
class SeuilGreeting extends StatelessWidget {
  final String greeting;
  final String date;
  const SeuilGreeting({super.key, required this.greeting, required this.date});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final type = Theme.of(context).textTheme;
    final simple = p == Palette.calme;
    final art = context.u.glass && !context.simplified;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(header: true, child: Text(greeting, style: type.headlineMedium?.copyWith(
          fontSize: simple ? 44 : 30, letterSpacing: -1,
        ))),
        const SizedBox(height: 6),
        Text(date, style: type.bodyLarge?.copyWith(color: p.muted)),
        if (art) ...[
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: CustomPaint(size: const Size(double.infinity, 106), painter: _River(context.u.isDark)),
          ),
        ],
      ]),
    );
  }
}

class SeuilAction extends StatelessWidget {
  final VoidCallback onPressed;
  const SeuilAction({super.key, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final bright = p == Palette.horizon || p == Palette.heure;
    return FilledButton(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        minimumSize: Size(0, context.u.primaryTap < 64 ? 64 : context.u.primaryTap),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        backgroundColor: bright ? coral : p.primary,
        foregroundColor: bright ? ink : p.onPrimary,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(19)),
      ),
      child: Row(children: [
        Expanded(child: Text('Préparer une sortie', style: TextStyle(
          fontSize: context.simplified ? 22 : 19, fontWeight: FontWeight.w700,
        ))),
        const SizedBox(width: 8),
        const Icon(Icons.arrow_forward_rounded, size: 26),
      ]),
    );
  }
}

class _River extends CustomPainter {
  final bool night;
  const _River(this.night);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final sky = night
        ? const [Color(0xFF313477), Color(0xFF996FA0), Color(0xFFFF9B79)]
        : const [Color(0xFFB5DFF4), Color(0xFFFFE6CC), Color(0xFFFFAF83)];
    final paint = Paint()..shader = LinearGradient(
      begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: sky,
    ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, paint);
    paint.shader = null;
    final light = night ? const Color(0xFFFFE8B4) : const Color(0xFFFF774E);
    canvas.drawCircle(Offset(w * .72, 43), 23, paint..color = light);
    if (night) {
      for (var i = 0; i < 21; i++) {
        canvas.drawCircle(Offset((i * 73 + 15) % w, (i * 19 % 41 + 4).toDouble()), i % 4 == 0 ? 1.2 : .65, paint);
      }
    }
    final ridge = Path()..moveTo(0, 40)
      ..cubicTo(w * .23, 12, w * .44, 87, w, 38)
      ..lineTo(w, h)..lineTo(0, h)..close();
    canvas.drawPath(ridge, paint..color = night ? const Color(0xFF574F89) : const Color(0xFF87B5CB));
    canvas.drawRect(Rect.fromLTWH(0, 74, w, h - 74), paint..color = night ? const Color(0xFF373873) : const Color(0xFF5487AB));
    final stone = night ? const Color(0xFF212657) : const Color(0xFF244666);
    final span = w / 4;
    for (var i = 0; i < 4; i++) {
      final x = span * i;
      canvas.drawPath(Path()..moveTo(x, 59)..lineTo(x + span, 59)..lineTo(x + span, 86)
        ..lineTo(x + span - 5, 86)..cubicTo(x + span - 5, 59, x + 5, 59, x + 5, 86)
        ..lineTo(x, 86)..close(), paint..color = stone);
      canvas.drawRect(Rect.fromLTWH(x + 4, 45, 2, 15), paint);
      canvas.drawCircle(Offset(x + 5, 44), 3, paint..color = const Color(0xFFFFE8BC));
    }
    for (var i = 0; i < 9; i++) {
      canvas.drawRect(Rect.fromLTWH(w * .72 - 21 + i * 13 % 25, 77 + i * 3.0, 26 - i * 1.6, 1.5), paint..color = const Color(0xFFFFD1A5));
    }
  }

  @override
  bool shouldRepaint(_River oldDelegate) => oldDelegate.night != night;
}
