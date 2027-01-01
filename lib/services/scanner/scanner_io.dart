import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'scanner_types.dart';

bool get supportsDocumentScanner => Platform.isWindows;

// Constant script: supplier names and invoice data never enter executable code.
const wiaScanScript = r'''
$ErrorActionPreference = 'Stop'
try {
  $dialog = New-Object -ComObject WIA.CommonDialog
  $jpeg = '{B96B3CAE-0728-11D3-9D7B-0000F81EF32E}'
  $image = $dialog.ShowAcquireImage(1, 1, 0, $jpeg, $true, $true, $false)
  if ($null -eq $image) { Write-Output 'CANCELLED'; exit 0 }
  if ($image.FormatID -ne $jpeg) {
    $processor = New-Object -ComObject WIA.ImageProcess
    $processor.Filters.Add($processor.FilterInfos.Item('Convert').FilterID)
    $processor.Filters.Item(1).Properties.Item('FormatID').Value = $jpeg
    $image = $processor.Apply($image)
  }
  $image.SaveFile($env:PURVA_SCAN_OUTPUT)
  Write-Output 'SCANNED'
} catch {
  Write-Output 'SCAN_FAILED'
  exit 1
}
''';

Future<ScannedDocument?> scanDocument() async {
  if (!supportsDocumentScanner) {
    throw const DocumentScanException(
      'Direct scanning needs the Windows desktop app and a Windows scanner driver. You can still upload a scan or photo.',
    );
  }
  final folder = await Directory.systemTemp.createTemp('purva_scan_');
  Process? process;
  try {
    final file = File('${folder.path}${Platform.pathSeparator}bill.jpg');
    final encoded = base64Encode([
      for (final unit in wiaScanScript.codeUnits) ...[unit & 255, unit >> 8],
    ]);
    process = await Process.start(
      'powershell.exe',
      ['-NoProfile', '-STA', '-EncodedCommand', encoded],
      environment: {'PURVA_SCAN_OUTPUT': file.path},
    );
    final output = process.stdout.transform(utf8.decoder).join();
    final errors = process.stderr.drain<void>();
    final exit = await process.exitCode.timeout(const Duration(minutes: 3));
    final status = (await output).trim();
    await errors;
    if (exit == 0 && status == 'CANCELLED') return null;
    if (exit != 0 || status != 'SCANNED' || !await file.exists()) {
      throw const DocumentScanException(
        'The scanner could not return an image. Check that it is connected, install the HP scanner driver, and try again. Upload is also available.',
      );
    }
    final bytes = await file.readAsBytes();
    if (bytes.length < 3 || bytes[0] != 255 || bytes[1] != 216) {
      throw const DocumentScanException(
        'The scanner returned an unreadable image. Please scan again or upload the bill.',
      );
    }
    return (
      bytes: bytes,
      fileName: 'scan_${DateTime.now().millisecondsSinceEpoch}.jpg',
      mimeType: 'image/jpeg',
    );
  } on TimeoutException {
    process?.kill();
    throw const DocumentScanException(
      'The scan took too long. Close the scanner dialog and try again.',
    );
  } on ProcessException {
    throw const DocumentScanException(
      'Windows could not open the scanner. Check the HP driver or use Upload.',
    );
  } finally {
    if (process != null) {
      process.kill();
      await process.exitCode;
    }
    if (await folder.exists()) await folder.delete(recursive: true);
  }
}
