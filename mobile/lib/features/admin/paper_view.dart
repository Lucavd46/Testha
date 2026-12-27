import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/device/papers.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';

/// Pages d'un PDF ou d'une photo, telles qu'elles sont. À placer dans une liste.
class PaperView extends ConsumerStatefulWidget {
  final Uint8List bytes;
  final String mime;
  const PaperView({super.key, required this.bytes, required this.mime});
  @override
  ConsumerState<PaperView> createState() => _PaperViewState();
}

class _PaperViewState extends ConsumerState<PaperView> {
  PaperPages? _pages;
  Object? _error;

  @override
  void initState() {
    super.initState();
    if (widget.mime == 'application/pdf') _open();
  }

  Future<void> _open() async {
    try {
      final p = await ref.read(papersProvider).open(widget.bytes);
      if (!mounted) return p.close();
      setState(() => _pages = p);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  void dispose() {
    _pages?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.mime != 'application/pdf') return _sheet(1, 1, Image.memory(widget.bytes, gaplessPlayback: true, excludeFromSemantics: true, errorBuilder: (_, _, _) => const _Unreadable()));
    if (_error != null) return const _Unreadable();
    final p = _pages;
    if (p == null) return const Skeleton(kind: SkeletonKind.detail, label: 'Ouverture du document');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (var i = 0; i < p.count; i++) _sheet(i + 1, p.count, AspectRatio(aspectRatio: p.ratio(i), child: _Page(pages: p, index: i)))]);
  }

  Widget _sheet(int n, int of, Widget page) => Padding(
        padding: const EdgeInsets.only(bottom: Space.m),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Page $n sur $of', style: TextStyle(color: context.palette.muted)),
          const SizedBox(height: Space.xs),
          Semantics(
            image: true, label: 'Image de la page $n sur $of',
            child: DecoratedBox(decoration: BoxDecoration(color: Colors.white, border: Border.all(color: context.palette.muted)), child: InteractiveViewer(maxScale: 5, child: page)),
          ),
        ]),
      );
}

class _Unreadable extends StatelessWidget {
  const _Unreadable();
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.all(Space.m), child: Text('Ce document ne peut pas être affiché.', style: TextStyle(color: context.palette.danger, fontWeight: FontWeight.w700)));
}

class _Page extends StatefulWidget {
  final PaperPages pages;
  final int index;
  const _Page({required this.pages, required this.index});
  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  ui.Image? _image;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    widget.pages.render(widget.index, 1200).then((i) => mounted ? setState(() => _image = i) : i.dispose(), onError: (Object _) {
      if (mounted) setState(() => _failed = true);
    });
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _failed ? const _Unreadable() : _image == null ? const SizedBox.expand() : RawImage(image: _image, fit: BoxFit.contain);
}

/// Une copie en grand.
class PaperScreen extends StatelessWidget {
  final String title;
  final Uint8List bytes;
  final String mime;
  const PaperScreen({super.key, required this.title, required this.bytes, required this.mime});
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: BarTitle(title)),
        body: ListView(padding: const EdgeInsets.all(Space.m), children: [PaperView(bytes: bytes, mime: mime)]),
      );
}
