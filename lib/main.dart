import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'connect.dart';
import 'fetch.dart';
import 'open_file.dart';
import 'style.dart';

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
    home: const StartPage(
      send: browserSend,
      openLink: openLink,
      chooseFile: chooseFile,
      listenForDrops: listenForDrops,
    ),
  );
}
