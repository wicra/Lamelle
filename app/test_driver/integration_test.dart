import 'package:integration_test/integration_test_driver.dart';

/// Waits for the result of `integration_test/app_test.dart`, already built and installed on the phone.
Future<void> main() => integrationDriver();
