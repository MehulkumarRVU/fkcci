import 'dart:io';

import 'package:integration_test/integration_test_driver_extended.dart';

/// Saves walkthrough screenshots to build/screenshots/.
Future<void> main() => integrationDriver(
      onScreenshot: (name, bytes, [args]) async {
        final f = File('build/screenshots/$name.png');
        await f.create(recursive: true);
        await f.writeAsBytes(bytes);
        return true;
      },
    );
