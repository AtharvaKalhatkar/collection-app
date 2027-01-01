import 'scanner_types.dart';

bool get supportsDocumentScanner => false;
Future<ScannedDocument?>
scanDocument() async => throw const DocumentScanException(
  'Direct scanning works in the Windows desktop app with the HP scanner driver installed. In this browser, scan with HP software and use Upload Bill Photos / PDFs.',
);
