import 'dart:typed_data';

typedef ScannedDocument = ({Uint8List bytes, String fileName, String mimeType});

class DocumentScanException implements Exception {
  final String message;
  const DocumentScanException(this.message);
  @override
  String toString() => message;
}
