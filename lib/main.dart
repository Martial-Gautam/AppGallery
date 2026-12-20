import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'connect.dart';
import 'fetch.dart';
import 'open_file.dart';
import 'style.dart';

// Read before the router rewrites the address.
void main() =>
    runApp(Screenwalk(link: Uri.base.fragment.replaceFirst(RegExp('^/'), '')));

class Screenwalk extends StatelessWidget {
  const Screenwalk({super.key, this.link = ''});

  final String link;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Screenwalk',
    debugShowCheckedModeBanner: false,
    theme: lightTable,
    // Swipe with a mouse too, not only a finger.
    scrollBehavior: const MaterialScrollBehavior().copyWith(
      dragDevices: PointerDeviceKind.values.toSet(),
    ),
    // The fragment is a deep link for StartPage, so every route name is it.
    onGenerateRoute: (_) => MaterialPageRoute<void>(
      builder: (_) => StartPage(
        send: browserSend,
        openLink: openLink,
        chooseFile: chooseFile,
        listenForDrops: listenForDrops,
        goHome: goHome,
        // From the site: #sample, or #repo=owner/name. Never a token.
        deepLink: link,
      ),
    ),
  );
}
