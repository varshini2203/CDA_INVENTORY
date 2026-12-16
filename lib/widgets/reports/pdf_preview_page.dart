// lib/widgets/reports/pdf_preview_page.dart
//
// In-app PDF preview used by the report screens' "Preview" button.
// Shows the pages with zoom, plus Print and Download buttons.

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

import 'package:cda_inventory/services/pdf_export_service.dart';

class PdfPreviewPage extends StatelessWidget {
  final Uint8List bytes;
  final String title;
  const PdfPreviewPage({super.key, required this.bytes, required this.title});

  String get _fileName => '${title.replaceAll(' ', '_')}.pdf';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFE9ECF1),
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF111827),
        elevation: 1,
        title: Text(title.replaceAll('_', ' '),
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        actions: [
          TextButton.icon(
            onPressed: () => Printing.layoutPdf(onLayout: (_) async => bytes, name: title)
                .catchError((_) => false),
            icon: const Icon(Icons.print_rounded, size: 18),
            label: const Text('Print'),
          ),
          const SizedBox(width: 4),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFE53935), foregroundColor: Colors.white, elevation: 0),
              onPressed: () async {
                try {
                  await PdfExportService.download(bytes, _fileName);
                } catch (e) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context)
                        .showSnackBar(SnackBar(content: Text('Download failed: $e')));
                  }
                }
              },
              icon: const Icon(Icons.download_rounded, size: 18),
              label: const Text('Download PDF'),
            ),
          ),
        ],
      ),
      body: PdfPreview(
        build: (_) async => bytes,
        pdfFileName: _fileName,
        canChangePageFormat: false,
        canChangeOrientation: false,
        canDebug: false,
        allowPrinting: false,
        allowSharing: false,
        loadingWidget: const Center(child: CircularProgressIndicator()),
        onError: (_, e) => Center(child: Text('Could not show preview: $e')),
      ),
    );
  }
}