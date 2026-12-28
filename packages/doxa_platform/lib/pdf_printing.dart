// SPDX-License-Identifier: GPL-3.0-or-later

/// Opens the Android print dialog for a prepared PDF.
abstract interface class PdfPrinting {
  /// Completes when Android accepts the job. The platform owns [path] from
  /// then on and deletes it when the dialog finishes.
  Future<void> printPdf(String path, String jobName);
}

final class FakePdfPrinting implements PdfPrinting {
  final calls = <({String path, String jobName})>[];

  @override
  Future<void> printPdf(String path, String jobName) async {
    calls.add((path: path, jobName: jobName));
  }
}
