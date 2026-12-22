import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mealio/features/auth/presentation/milo_scene.dart';

const _channel = MethodChannel('tarelino/milo');
final _actor = find.byKey(const Key('milo-interactive'));
const _empty = SizedBox.shrink();

Widget _scene({
  MiloPose pose = MiloPose.wave,
  bool visible = true,
  bool reduce = false,
  double density = 3,
  double height = 330,
}) => Directionality(
  textDirection: TextDirection.ltr,
  child: MediaQuery(
    data: MediaQueryData(
      size: const Size(390, 844),
      devicePixelRatio: density,
      disableAnimations: reduce,
    ),
    child: TickerMode(
      enabled: visible,
      child: Center(
        child: SizedBox(
          width: 390,
          height: height,
          child: MiloScene(pose: pose, top: 65),
        ),
      ),
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  Iterable<MethodCall> commands(String name) =>
      calls.where((m) => m.method == name);
  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      return call.method == 'create' ? 22 + commands('create').length : null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(_channel, null));

  testWidgets('One Android texture follows touch and changes poses in place', (
    t,
  ) async {
    await t.pumpWidget(_scene());
    await t.pump();
    expect(commands('create').single.arguments, {
      'pose': 'wave',
      'width': 1110,
      'height': 888,
    });
    expect(t.widget<Texture>(find.byType(Texture)).textureId, 23);
    final finger = await t.startGesture(t.getCenter(_actor));
    await finger.moveBy(const Offset(89, -34));
    await t.pump();
    final look = commands('look').last.arguments;
    expect(look['x'], closeTo(.57, .02));
    expect(look['y'], closeTo(-.27, .02));
    await finger.up();
    await t.pump(const Duration(milliseconds: 400));
    expect(commands('look').last.arguments, {'id': 23, 'x': 0.0, 'y': 0.0});
    await t.tap(_actor);
    await t.pump(const Duration(milliseconds: 200));
    await t.tap(_actor);
    await t.pump();
    expect(commands('act').map((m) => m.arguments['action']), [
      'cherish',
      'five',
    ]);
    await t.pumpWidget(_scene(pose: MiloPose.shy));
    await t.tap(_actor);
    expect(commands('pose').last.arguments, {'id': 23, 'pose': 'shy'});
    expect(commands('act').last.arguments['action'], 'wink');
    expect(commands('create'), hasLength(1));
    await t.pumpWidget(_empty);
    expect(commands('dispose').single.arguments, {'id': 23});
  });

  testWidgets('The physical artwork determines the bounded 5:4 buffer', (
    t,
  ) async {
    for (final (density, height, expectedWidth) in [
      (1.0, 330.0, 480),
      (2.0, 330.0, 740),
      (2.0, 465.0, 1070), // The clipped camera frame is wider than the screen.
      (4.0, 465.0, 1280),
    ]) {
      await t.pumpWidget(_scene(density: density, height: height));
      await t.pump();
      final args = commands('create').last.arguments;
      expect(args['width'], expectedWidth);
      expect(args['height'], expectedWidth * 4 ~/ 5);
      await t.pumpWidget(_empty);
    }
    expect(commands('create'), hasLength(4));
    expect(commands('dispose'), hasLength(4));
  });

  testWidgets('Keyboard resizing and brief growth reuse the live texture', (
    t,
  ) async {
    await t.pumpWidget(_scene());
    await t.pump();
    await t.pumpWidget(_scene(height: 154));
    await t.pump(const Duration(seconds: 1));
    await t.pumpWidget(_scene(height: 465));
    await t.pump(const Duration(milliseconds: 100));
    await t.pumpWidget(_scene());
    await t.pump(const Duration(seconds: 1));
    expect(commands('create'), hasLength(1));
    expect(commands('dispose'), isEmpty);
    await t.pumpWidget(_empty);
  });

  testWidgets('A denser display swaps buffers only once and keeps the pose', (
    t,
  ) async {
    await t.pumpWidget(_scene(density: 2));
    await t.pump();
    await t.pumpWidget(_scene());
    await t.pump(const Duration(milliseconds: 100));
    await t.pumpWidget(_scene(density: 4, pose: MiloPose.shy));
    expect(t.widget<Texture>(find.byType(Texture)).textureId, 23);
    await t.pump(const Duration(milliseconds: 400));
    await t.pump();
    expect(commands('create'), hasLength(2));
    expect(commands('create').last.arguments, {
      'pose': 'shy',
      'width': 1280,
      'height': 1024,
    });
    expect(t.widget<Texture>(find.byType(Texture)).textureId, 24);
    expect(commands('dispose').single.arguments, {'id': 23});
    await t.pumpWidget(_empty);
    expect(commands('dispose').last.arguments, {'id': 24});
  });

  testWidgets('Taps during a density change reach the replacement once', (
    t,
  ) async {
    await t.pumpWidget(_scene(density: 2));
    await t.pump();
    final ready = Completer<int>();
    messenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      return call.method == 'create' ? await ready.future : null;
    });
    await t.pumpWidget(_scene());
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(_actor);
    expect(commands('act').single.arguments, {'id': 23, 'action': 'cherish'});
    ready.complete(24);
    await t.pump();
    await t.pump();
    expect(commands('act'), hasLength(2));
    expect(commands('act').last.arguments, {'id': 24, 'action': 'cherish'});
    await t.pumpWidget(_empty);
  });

  testWidgets('A failed upgrade leaves the original renderer interactive', (
    t,
  ) async {
    await t.pumpWidget(_scene(density: 2));
    await t.pump();
    messenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      if (call.method == 'create') {
        throw PlatformException(code: 'unavailable');
      }
      return null;
    });
    await t.pumpWidget(_scene());
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    await t.tap(_actor);
    await t.pump(const Duration(seconds: 1));
    expect(commands('create'), hasLength(2));
    expect(commands('act').single.arguments['id'], 23);
    expect(commands('dispose'), isEmpty);
    await t.pumpWidget(_empty);
    expect(commands('dispose').single.arguments, {'id': 23});
  });

  testWidgets(
    'Covered routes stop rendering and resume without a second texture',
    (t) async {
      await t.pumpWidget(_scene());
      await t.pump();
      await t.pumpWidget(_scene(visible: false));
      await t.pumpWidget(_scene());
      expect(commands('visible').map((m) => m.arguments['visible']), [
        false,
        true,
      ]);
      expect(commands('create'), hasLength(1));
      await t.pumpWidget(_empty);
    },
  );

  testWidgets('Reduced motion avoids creating the Android renderer', (t) async {
    await t.pumpWidget(_scene(reduce: true));
    await t.pumpAndSettle();
    await t.tap(_actor);
    await t.pumpAndSettle();
    expect(calls, isEmpty);
    expect(find.byType(Texture), findsNothing);
    expect(find.byKey(const Key('milo-wave')), findsOneWidget);
  });

  testWidgets('A route disposed during create releases a late first frame', (
    t,
  ) async {
    final response = Completer<int>();
    messenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      return call.method == 'create' ? await response.future : null;
    });
    await t.pumpWidget(_scene());
    await t.pumpWidget(_empty);
    response.complete(94);
    await t.pump();
    expect(commands('dispose').single.arguments, {'id': 94});
  });

  testWidgets(
    'Loss of EGL reverts to accessible artwork without an animation loop',
    (t) async {
      await t.pumpWidget(_scene());
      await t.pump();
      expect(find.byType(Texture), findsOneWidget);
      await messenger.handlePlatformMessage(
        _channel.name,
        _channel.codec.encodeMethodCall(const MethodCall('lost', 23)),
        null,
      );
      await t.pumpAndSettle();
      expect(find.byType(Texture), findsNothing);
      await t.tap(_actor);
      await t.pump(const Duration(seconds: 1));
      await t.pumpAndSettle();
      expect(commands('act'), isEmpty);
      expect(t.takeException(), isNull);
    },
  );
}
