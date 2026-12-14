// lib/services/excel_export_web.dart
//
// Web-only implementation: triggers a browser file download via a Blob +
// temporary anchor link. Only ever compiled in when targeting Flutter Web
// (selected by the conditional import in excel_export_service.dart).
// Also used for PDF downloads (pass mimeType: 'application/pdf').

import 'dart:async';
import 'dart:html' as html;
import 'dart:typed_data';

Future<void> saveOrDownload(List<int> bytes, String filename,
    {String mimeType =
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'}) async {
  final blob = html.Blob([Uint8List.fromList(bytes)], mimeType);
  final url = html.Url.createObjectUrlFromBlob(blob);
  final anchor = html.AnchorElement(href: url)
    ..setAttribute('download', filename)
    ..style.display = 'none';
  // The link must be in the page for some browsers, and the URL must stay
  // alive for a moment or the download can be cancelled.
  html.document.body?.append(anchor);
  anchor.click();
  anchor.remove();
  Timer(const Duration(seconds: 5), () => html.Url.revokeObjectUrl(url));
}