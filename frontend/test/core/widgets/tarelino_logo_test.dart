import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mealio/core/widgets/tarelino_logo.dart';

const _primary = 'assets/tarelino/logo.webp';
const _original = 'assets/tarelino/logo.png';

class _Bundle extends CachingAssetBundle {
  _Bundle(this.blocked);
  final Set<String> blocked;
  final List<String> requests = [];

  @override
  Future<ByteData> load(String key) async {
    if (key == _primary || key == _original) {
      requests.add(key);
      if (blocked.contains(key)) throw StateError('Test asset unavailable');
    }
    return rootBundle.load(key);
  }
}

Widget _header(AssetBundle bundle, double width) => MaterialApp(
  home: DefaultAssetBundle(
    bundle: bundle,
    child: Center(child: TarelinoLogo(width: width)),
  ),
);

void main() {
  for (final (name, dimensions) in [
    ('logo', (2500, 580)),
    ('google', (88, 88)),
  ]) {
    test('$name keeps the original pixels and alpha channel', () async {
      Future<ByteData> pixels(String path) async {
        final data = await rootBundle.load(path);
        final codec = await ui.instantiateImageCodec(
          Uint8List.sublistView(data),
        );
        try {
          final image = (await codec.getNextFrame()).image;
          try {
            expect((image.width, image.height), dimensions);
            return (await image.toByteData())!;
          } finally {
            image.dispose();
          }
        } finally {
          codec.dispose();
        }
      }

      final primary = Uint8List.sublistView(
        await pixels('assets/tarelino/$name.webp'),
      );
      final original = Uint8List.sublistView(
        await pixels('assets/tarelino/$name.png'),
      );
      expect(primary.length, original.length);
      // rawRgba is premultiplied. Only partially transparent edge colours
      // can differ by one level when the codecs round the multiplication.
      for (var i = 0; i < original.length; i += 4) {
        final alpha = original[i + 3];
        if (primary[i + 3] != alpha) fail('Alpha changed at byte $i');
        final tolerance = alpha > 0 && alpha < 255 ? 1 : 0;
        for (var c = i; c < i + 3; c++) {
          if ((primary[c] - original[c]).abs() > tolerance) {
            fail('$name changed at byte $c');
          }
        }
      }
    });
  }

  testWidgets('when WebP fails, the original PNG is requested', (tester) async {
    final bundle = _Bundle({_primary});
    await tester.pumpWidget(_header(bundle, 108));
    await tester.pumpAndSettle();
    expect(bundle.requests, [_primary, _original]);
    expect(find.text('tarelino'), findsNothing);
    expect(find.bySemanticsLabel('Tarelino'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a failed asset keeps the logo size and one accessible name', (
    tester,
  ) async {
    final bundle = _Bundle({_primary, _original});
    await tester.pumpWidget(_header(bundle, 133));
    await tester.pumpAndSettle();
    expect(bundle.requests, [_primary, _original]);
    expect(find.text('tarelino'), findsOneWidget);
    expect(find.bySemanticsLabel('Tarelino'), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(TarelinoLogo)), const Size(133, 30.856));
    await tester.pumpWidget(_header(bundle, 104));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(TarelinoLogo)), const Size(104, 24.128));
    expect(tester.takeException(), isNull);
  });
}
