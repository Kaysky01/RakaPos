import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:menu_kasir/penjualan/penjualan_screen.dart';

void main() {
  testWidgets('popup muncul saat kursor diarahkan ke kotak atau saat kotak terpilih', (t) async {
    final f = FocusNode();
    addTearDown(f.dispose);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
          body:
              Center(child: kotakPopupUji(focusNode: f, popup: const Text('isi popup'), child: const Text('DWITXL')))),
    ));
    expect(find.text('isi popup'), findsNothing);

    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(t.getCenter(find.text('DWITXL')));
    await t.pumpAndSettle();
    expect(find.text('isi popup'), findsOneWidget);
    await mouse.moveTo(Offset.zero);
    await t.pumpAndSettle();
    expect(find.text('isi popup'), findsNothing);

    // Kotak terpilih (panah): popup tetap ada walau kursor lewat lalu pergi.
    f.requestFocus();
    await t.pumpAndSettle();
    await mouse.moveTo(t.getCenter(find.text('DWITXL')));
    await mouse.moveTo(Offset.zero);
    await t.pumpAndSettle();
    expect(find.text('isi popup'), findsOneWidget);
    f.unfocus();
    await t.pumpAndSettle();
    expect(find.text('isi popup'), findsNothing);
  });
}
