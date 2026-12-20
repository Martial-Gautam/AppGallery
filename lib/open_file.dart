import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

Future<Uint8List> _read(web.File file) async =>
    (await file.arrayBuffer().toDart).toDart.asUint8List();

/// Shows the browser's file picker. The file is read in this tab.
void chooseFile(void Function(Future<Uint8List>) opened) {
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..accept = '.zip';
  input.onchange = ((web.Event _) {
    final file = input.files?.item(0);
    if (file != null) opened(_read(file));
  }).toJS;
  input.click();
}

/// Lets a file be dropped anywhere on the page.
void listenForDrops({
  required void Function(bool) over,
  required void Function(Future<Uint8List>) opened,
}) {
  web.document.ondragover = ((web.DragEvent e) {
    e.preventDefault();
    over(true);
  }).toJS;
  web.document.ondragleave = ((web.DragEvent e) {
    if (e.relatedTarget == null) over(false);
  }).toJS;
  web.document.ondrop = ((web.DragEvent e) {
    e.preventDefault();
    over(false);
    final file = e.dataTransfer?.files.item(0);
    if (file != null) opened(_read(file));
  }).toJS;
}

/// Opens [url] in a new tab, without giving it a handle on this one.
/// Opens [url] in a new tab, or in this one when a pop-up blocker refuses.
void openLink(Uri url) {
  // 'noopener' would hide whether the tab opened, so the opener is cut by hand.
  final tab = web.window.open(url.toString(), '_blank');
  if (tab == null) {
    web.window.location.assign(url.toString());
  } else {
    tab.opener = null;
  }
}

/// The product page, one folder up from the viewer, in this tab.
void goHome() => web.window.location.assign('../');
