// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import 'dictionary_imports.dart';
import 'document_files.dart';
import 'download_conditions.dart';
import 'doxa_platform_pigeon.dart';
import 'library_folders.dart';
import 'pdf_documents.dart';
import 'pdf_printing.dart';
import 'pdf_saves.dart';
import 'text_recognition.dart';

abstract class DoxaPlatformPlatform extends PlatformInterface {
  /// Constructs a DoxaPlatformPlatform.
  DoxaPlatformPlatform() : super(token: _token);

  static final Object _token = Object();

  static DoxaPlatformPlatform _instance = PigeonDoxaPlatform();

  /// The instance of [DoxaPlatformPlatform] to use.
  ///
  /// Defaults to [PigeonDoxaPlatform].
  static DoxaPlatformPlatform get instance => _instance;

  /// Platform-specific implementations should set this with their own
  /// platform-specific class that extends [DoxaPlatformPlatform] when
  /// they register themselves.
  static set instance(DoxaPlatformPlatform instance) {
    PlatformInterface.verifyToken(instance, _token);
    _instance = instance;
  }

  PdfDocuments get pdfDocuments =>
      throw UnsupportedError('PDF document access is not available.');

  PdfPrinting get pdfPrinting =>
      throw UnsupportedError('PDF printing is not available.');

  PdfSaves get pdfSaves =>
      throw UnsupportedError('PDF saving is not available.');

  LibraryFolders get libraryFolders =>
      throw UnsupportedError('Library folders are not available.');

  DocumentFiles get documentFiles =>
      throw UnsupportedError('Document files are not available.');

  DictionaryImports get dictionaryImports =>
      throw UnsupportedError('Dictionary imports are not available.');

  DownloadConditions get downloadConditions =>
      throw UnsupportedError('Download conditions are not available.');

  TextRecognition get textRecognition =>
      throw UnsupportedError('Text recognition is not available.');

  Future<String?> getPlatformVersion() {
    throw UnimplementedError('platformVersion() has not been implemented.');
  }

  /// Opens [uri] in another app; see [DoxaPlatform.openUri].
  Future<bool> openUri(String uri) {
    throw UnimplementedError('openUri() has not been implemented.');
  }

  Future<int?> getAccentColor() {
    throw UnimplementedError('getAccentColor() has not been implemented.');
  }

  Future<void> setKeepScreenOn(bool keepOn) {
    throw UnimplementedError('setKeepScreenOn() has not been implemented.');
  }

  Future<String> getDataDirectory() {
    throw UnimplementedError('getDataDirectory() has not been implemented.');
  }
}
