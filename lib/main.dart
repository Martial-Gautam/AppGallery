import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'gallery.dart';
import 'open_file.dart';
import 'style.dart';
import 'viewer.dart';

void main() => runApp(const AppGallery());

class AppGallery extends StatelessWidget {
  const AppGallery({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'AppGallery',
    debugShowCheckedModeBanner: false,
    theme: lightTable,
    // Swipe with a mouse too, not only a finger.
    scrollBehavior: const MaterialScrollBehavior().copyWith(
      dragDevices: PointerDeviceKind.values.toSet(),
    ),
    home: const StartPage(),
  );
}

class StartPage extends StatefulWidget {
  const StartPage({super.key});

  @override
  State<StartPage> createState() => _StartPageState();
}

class _StartPageState extends State<StartPage> {
  bool _over = false, _opening = false;
  String? _error;
  int _latest = 0;

  @override
  void initState() {
    super.initState();
    listenForDrops(over: (v) => setState(() => _over = v), opened: _open);
  }

  Future<void> _open(Future<Uint8List> file) async {
    final turn = ++_latest; // only the last file chosen is opened
    setState(() {
      _opening = true;
      _error = null;
    });
    try {
      final bytes = await file;
      if (!mounted || turn != _latest) return;
      final gallery = Gallery.open(bytes);
      // A file dropped while a gallery is open takes its place.
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute<void>(builder: (_) => GalleryPage(gallery)),
        (r) => r.isFirst,
      );
    } on GalleryError catch (e) {
      _fail(e.message);
    } catch (_) {
      if (turn == _latest) _fail('The browser could not read this file. Try choosing it again.');
    } finally {
      if (mounted && turn == _latest) setState(() => _opening = false);
    }
  }

  void _fail(String message) {
    if (!mounted) return;
    // A wrong file leaves an open gallery where it is.
    if (Navigator.of(context).canPop()) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    } else {
      setState(() => _error = message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('See every screen of your app', style: text.displaySmall),
                  const SizedBox(height: 16),
                  Text(
                    'Open a gallery to flick through each screen when it is full, empty, loading or offline, on small phones and tablets.',
                    style: text.bodyLarge,
                  ),
                  const SizedBox(height: 32),
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 120),
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
                    decoration: BoxDecoration(
                      color: _over ? Tones.paper : Tones.sheet,
                      border: Border.all(color: _over ? Tones.marker : Tones.edge, width: 2),
                    ),
                    child: Column(
                      children: [
                        Text('Drop gallery.zip here', style: text.titleLarge),
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: _opening ? null : () => chooseFile(_open),
                          child: Text(_opening ? 'Opening' : 'Choose file'),
                        ),
                        if (_error case final e?) ...[
                          const SizedBox(height: 16),
                          Semantics(
                            liveRegion: true,
                            child: Text(e, textAlign: TextAlign.center, style: const TextStyle(color: Tones.alert)),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text('Your file stays in this browser tab.', style: text.bodyMedium),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
