import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_pos/shared/widgets/dialogs/app_update_alert.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:upgrader/upgrader.dart';
import 'package:version/version.dart';

/// A store that answers with a fixed listing instead of scraping Play / Apple.
class _FakeStore extends UpgraderStore {
  _FakeStore(this.storeVersion);

  final String storeVersion;

  @override
  Future<UpgraderVersionInfo> getVersionInfo({
    required UpgraderState state,
    required Version installedVersion,
    required String? country,
    required String? language,
  }) async => UpgraderVersionInfo(
    appStoreListingURL:
        'https://play.google.com/store/apps/details'
        '?id=com.cybrosys.mobo_pos',
    appStoreVersion: Version.parse(storeVersion),
    installedVersion: installedVersion,
  );
}

/// An [Upgrader] for an installed 1.0.0 against a store listing at [store].
Upgrader _upgrader({required String store, String? minAppVersion}) {
  UpgraderStore fake() => _FakeStore(store);
  return Upgrader(
    minAppVersion: minAppVersion,
    storeController: UpgraderStoreController(
      onAndroid: fake,
      oniOS: fake,
      onLinux: fake,
      onMacOS: fake,
      onWindows: fake,
    ),
  )..installPackageInfo(
    packageInfo: PackageInfo(
      appName: 'Mobo POS',
      packageName: 'com.cybrosys.mobo_pos',
      version: '1.0.0',
      buildNumber: '2',
    ),
  );
}

Future<void> _pump(WidgetTester tester, Upgrader upgrader) async {
  await tester.pumpWidget(
    MaterialApp(
      home: AppUpdateAlert(
        upgrader: upgrader,
        child: const Scaffold(body: Text('home')),
      ),
    ),
  );
  // The store lookup, then the dialog's Future.delayed(Duration.zero).
  await tester.pumpAndSettle();
  await tester.pump(const Duration(milliseconds: 10));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('no dialog when the store has the installed version', (
    tester,
  ) async {
    await _pump(tester, _upgrader(store: '1.0.0'));

    expect(find.text('Update Required'), findsNothing);
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('a newer store version shows Update Now and Maybe Later', (
    tester,
  ) async {
    await _pump(tester, _upgrader(store: '1.0.1'));

    expect(find.text('Update Required'), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);
    expect(find.text('Update Now'), findsOneWidget);
    expect(find.text('Maybe Later'), findsOneWidget);

    await tester.tap(find.text('Maybe Later'));
    await tester.pumpAndSettle();
    expect(find.text('Update Required'), findsNothing);
  });

  testWidgets('below the minimum version the dialog cannot be dismissed', (
    tester,
  ) async {
    await _pump(tester, _upgrader(store: '1.0.1', minAppVersion: '1.0.1'));

    expect(find.text('Update Required'), findsOneWidget);
    expect(find.text('Update Now'), findsOneWidget);
    expect(find.text('Maybe Later'), findsNothing);

    // Neither the back button nor a tap on the barrier closes it.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('Update Required'), findsOneWidget);
  });
}
