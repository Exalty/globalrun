import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'human_error.dart';

/// Utilitas pembuka URL eksternal dengan validasi skema HTTP/HTTPS dan
/// penanganan error ramah pengguna jika browser tidak tersedia atau gagal.
class SafeUrlLauncher {
  static Uri? parseSafeHttpUri(String? rawUrl) {
    if (rawUrl == null) return null;
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return null;

    final uri = Uri.tryParse(trimmed);
    if (uri == null) return null;
    if ((uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) {
      return null;
    }
    return uri;
  }

  static Future<bool> open(
    BuildContext context,
    String? rawUrl, {
    String? errorMessage,
  }) async {
    final uri = parseSafeHttpUri(rawUrl);
    if (uri == null) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(errorMessage ?? 'Tautan tidak valid atau tidak dapat dibuka.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return false;
    }

    try {
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              errorMessage ?? 'Tidak ditemukan aplikasi browser untuk membuka tautan ini.',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return ok;
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              HumanError.toMessage(
                e,
                defaultMessage: errorMessage ?? 'Tidak dapat membuka tautan eksternal.',
              ),
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return false;
    }
  }
}
